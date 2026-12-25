// Package nines is the production server: accounts, billing, backup and the metered way to Claude.
package nines

import (
	"crypto/ecdsa"
	"encoding/base64"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

type Config struct {
	Env         string // "production" or "development"
	Version     string
	Addr        string
	MetricsAddr string
	PublicURL   string
	DatabaseURL string
	MasterKeys  []MasterKey // the first encrypts, all decrypt
	IPHeader    string      // set by the host's proxy; empty means the connection's own address

	BundleID string
	Apple    AppleConfig
	Stripe   StripeConfig
	Claude   ClaudeConfig

	SupportEmail string
	LegalName    string
	DevLogin     bool
}

type AppleConfig struct {
	TeamID       string
	SignInKeyID  string
	SignInKey    *ecdsa.PrivateKey
	StoreKeyID   string
	StoreIssuer  string
	StoreKey     *ecdsa.PrivateKey
	Products     []string
	JWKSURL      string
	TokenURL     string
	RevokeURL    string
	StoreURL     string
	StoreTestURL string
}

type StripeConfig struct {
	Key           string
	WebhookSecret string
	PriceMonthly  string
	PriceYearly   string
	AutomaticTax  bool
	// The switch for the web checkout button. Apple allows it on the US storefront only, and may change that.
	LinkInApp bool
	BaseURL   string
}

func (s StripeConfig) on() bool { return s.Key != "" }

type ClaudeConfig struct {
	Key           string
	BaseURL       string
	Models        []string
	TrialMicros   int64
	MonthlyMicros int64
}

type env struct {
	get     func(string) string
	missing []string
	errs    []error
}

func (e *env) str(name, fallback string) string {
	if v := strings.TrimSpace(e.get(name)); v != "" {
		return v
	}
	return fallback
}
func (e *env) must(name string) string {
	v := e.str(name, "")
	if v == "" {
		e.missing = append(e.missing, name)
	}
	return v
}
func (e *env) flag(name string) bool { return e.str(name, "") == "1" }
func (e *env) dollars(name, fallback string) int64 {
	f, err := strconv.ParseFloat(e.str(name, fallback), 64)
	if err != nil || f < 0 {
		e.errs = append(e.errs, fmt.Errorf("%s must be an amount in dollars", name))
	}
	return int64(f * 1e6)
}
func (e *env) key(name string) *ecdsa.PrivateKey {
	v := e.str(name, "")
	if v == "" {
		return nil
	}
	k, err := jwt.ParseECPrivateKeyFromPEM([]byte(strings.ReplaceAll(v, `\n`, "\n")))
	if err != nil {
		e.errs = append(e.errs, fmt.Errorf("%s isn't a .p8 key: %w", name, err))
	}
	return k
}

// LoadConfig reads the environment and refuses to start on anything half set up.
func LoadConfig(getenv func(string) string) (Config, error) {
	if getenv == nil {
		getenv = os.Getenv
	}
	e := &env{get: getenv}
	c := Config{
		Env:          e.str("NINES_ENV", "production"),
		Version:      e.str("NINES_VERSION", "dev"),
		Addr:         e.str("ADDR", ":8080"),
		MetricsAddr:  e.str("METRICS_ADDR", ":9091"),
		PublicURL:    strings.TrimRight(e.must("PUBLIC_URL"), "/"),
		DatabaseURL:  e.must("DATABASE_URL"),
		IPHeader:     e.str("CLIENT_IP_HEADER", ""),
		BundleID:     e.str("APPLE_BUNDLE_ID", "com.maruthgoyal.nines"),
		SupportEmail: e.must("SUPPORT_EMAIL"),
		LegalName:    e.must("LEGAL_NAME"),
		DevLogin:     e.flag("DEV_LOGIN"),
		Apple: AppleConfig{
			TeamID:       e.str("APPLE_TEAM_ID", ""),
			SignInKeyID:  e.str("APPLE_SIGNIN_KEY_ID", ""),
			SignInKey:    e.key("APPLE_SIGNIN_KEY"),
			StoreKeyID:   e.str("APPLE_STORE_KEY_ID", ""),
			StoreIssuer:  e.str("APPLE_STORE_ISSUER_ID", ""),
			StoreKey:     e.key("APPLE_STORE_KEY"),
			Products:     strings.Split(e.str("APPLE_PRODUCTS", "com.maruthgoyal.nines.monthly,com.maruthgoyal.nines.yearly"), ","),
			JWKSURL:      "https://appleid.apple.com/auth/keys",
			TokenURL:     "https://appleid.apple.com/auth/token",
			RevokeURL:    "https://appleid.apple.com/auth/revoke",
			StoreURL:     "https://api.storekit.itunes.apple.com",
			StoreTestURL: "https://api.storekit-sandbox.itunes.apple.com",
		},
		Stripe: StripeConfig{
			Key:           e.str("STRIPE_SECRET_KEY", ""),
			WebhookSecret: e.str("STRIPE_WEBHOOK_SECRET", ""),
			PriceMonthly:  e.str("STRIPE_PRICE_MONTHLY", ""),
			PriceYearly:   e.str("STRIPE_PRICE_YEARLY", ""),
			AutomaticTax:  e.flag("STRIPE_AUTOMATIC_TAX"),
			LinkInApp:     e.flag("STRIPE_LINK_IN_APP"),
			BaseURL:       "https://api.stripe.com",
		},
		Claude: ClaudeConfig{
			Key:           e.must("ANTHROPIC_API_KEY"),
			BaseURL:       e.str("ANTHROPIC_BASE_URL", "https://api.anthropic.com"),
			Models:        strings.Split(e.str("CLAUDE_MODELS", "claude-opus-5-6"), ","),
			TrialMicros:   e.dollars("TRIAL_BUDGET_USD", "2"),
			MonthlyMicros: e.dollars("MONTHLY_BUDGET_USD", "12"),
		},
	}
	for _, part := range strings.Split(e.must("MASTER_KEYS"), ",") {
		id, raw, _ := strings.Cut(part, ":")
		b, err := base64.StdEncoding.DecodeString(raw)
		n, idErr := strconv.ParseUint(id, 10, 8)
		if part != "" && (err != nil || idErr != nil || len(b) != 32) {
			e.errs = append(e.errs, errors.New("MASTER_KEYS must look like 1:<32 bytes in base64>, newest first"))
			break
		}
		c.MasterKeys = append(c.MasterKeys, MasterKey{ID: byte(n), Key: b})
	}
	if c.Env != "production" && c.Env != "development" {
		e.errs = append(e.errs, errors.New("NINES_ENV must be production or development"))
	}
	if c.Env == "production" {
		if c.DevLogin {
			e.errs = append(e.errs, errors.New("DEV_LOGIN lets anyone in, so it can't be on in production"))
		}
		if !strings.HasPrefix(c.PublicURL, "https://") {
			e.errs = append(e.errs, errors.New("PUBLIC_URL must be https in production"))
		}
		// Without this key, deleting an account couldn't tell Apple, which App Review requires.
		if c.Apple.SignInKey == nil || c.Apple.TeamID == "" || c.Apple.SignInKeyID == "" {
			e.missing = append(e.missing, "APPLE_SIGNIN_KEY, APPLE_SIGNIN_KEY_ID and APPLE_TEAM_ID")
		}
		if c.Apple.StoreKey == nil || c.Apple.StoreKeyID == "" || c.Apple.StoreIssuer == "" {
			e.missing = append(e.missing, "APPLE_STORE_KEY, APPLE_STORE_KEY_ID and APPLE_STORE_ISSUER_ID")
		}
	}
	if c.Stripe.on() && (c.Stripe.WebhookSecret == "" || c.Stripe.PriceMonthly == "" || c.Stripe.PriceYearly == "") {
		e.missing = append(e.missing, "STRIPE_WEBHOOK_SECRET, STRIPE_PRICE_MONTHLY and STRIPE_PRICE_YEARLY (needed with STRIPE_SECRET_KEY)")
	}
	if len(e.missing) > 0 {
		e.errs = append(e.errs, fmt.Errorf("not set: %s", strings.Join(e.missing, "; ")))
	}
	return c, errors.Join(e.errs...)
}

const (
	sessionLife = 90 * 24 * time.Hour
	// Bump when what goes to Anthropic, or why, changes. Everyone is asked again.
	consentVersion = 1
)
