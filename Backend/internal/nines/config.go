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
	// Where DatabaseURL came from, when it can change while the server runs.
	DatabaseFile string
	// When the chores say that the database is filling up, in bytes.
	DatabaseAlert int64
	MasterKeys    []MasterKey // the first encrypts, all decrypt
	AdminHeader   string      // set by the login in front of the admin page: who it is
	IPHeader      string      // set by the host's proxy; empty means the connection's own address
	// Cloud Run stops the machine between requests, so nothing runs in the background and metrics can't be collected.
	Serverless bool

	BundleID string
	Apple    AppleConfig
	Claude   ClaudeConfig
	Voice    VoiceConfig

	SupportEmail string
	LegalName    string
	DevLogin     bool
	// Until then everyone has the whole plan for free, for friends on TestFlight. Leave it empty once the app is for sale.
	FriendsUntil time.Time
}

type AppleConfig struct {
	TeamID      string
	SignInKeyID string
	SignInKey   *ecdsa.PrivateKey
	StoreKeyID  string
	StoreIssuer string
	StoreKey    *ecdsa.PrivateKey
	Products    []string
	// Lets the coach text first. Both empty means it can't, and everything else works.
	PushKeyID   string
	PushKey     *ecdsa.PrivateKey
	PushURL     string
	PushTestURL string
	// Asks Apple whether a phone has had a trial. SignInKey needs DeviceCheck turned on for it.
	OneTrialPerPhone bool
	JWKSURL          string
	TokenURL         string
	RevokeURL        string
	PhoneURL         string
	StoreURL         string
	StoreTestURL     string
}

type ClaudeConfig struct {
	// Tells the app to talk to Claude by itself instead of through here.
	Direct        bool
	Key           string
	BaseURL       string
	Models        []string
	TrialMicros   int64
	MonthlyMicros int64
	// What all free trials together may cost in a day. Zero stops them.
	TrialDayMicros int64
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

// day is the end of that day, in UTC. Left empty, it's long past.
func (e *env) day(name string) time.Time {
	v := e.str(name, "")
	if v == "" {
		return time.Time{}
	}
	t, err := time.Parse(time.DateOnly, v)
	if err != nil {
		e.errs = append(e.errs, fmt.Errorf("%s must be a day like 2027-03-31", name))
	}
	return t.AddDate(0, 0, 1)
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
// The admin page, `migrate` and `rotate` do without the keys, so they never have to be given any.
func LoadConfig(command string, getenv func(string) string) (Config, error) {
	keyless := command == "admin" || command == "migrate" || command == "rotate"
	if getenv == nil {
		getenv = os.Getenv
	}
	e := &env{get: getenv}
	c := Config{
		Env:          e.str("NINES_ENV", "production"),
		Version:      e.str("NINES_VERSION", "dev"),
		Addr:         e.str("ADDR", ":"+e.str("PORT", "8080")),
		MetricsAddr:  e.str("METRICS_ADDR", ":9091"),
		PublicURL:    strings.TrimRight(e.must("PUBLIC_URL"), "/"),
		DatabaseURL:  e.str("DATABASE_URL", ""),
		IPHeader:     e.str("CLIENT_IP_HEADER", ""),
		AdminHeader:  e.str("ADMIN_USER_HEADER", "X-Goog-Authenticated-User-Email"),
		Serverless:   e.str("K_SERVICE", "") != "",
		BundleID:     e.str("APPLE_BUNDLE_ID", "com.maruthgoyal.nines"),
		SupportEmail: e.must("SUPPORT_EMAIL"),
		LegalName:    e.must("LEGAL_NAME"),
		DevLogin:     e.flag("DEV_LOGIN"),
		FriendsUntil: e.day("FRIENDS_UNTIL"),
		Apple: AppleConfig{
			TeamID:           e.str("APPLE_TEAM_ID", ""),
			SignInKeyID:      e.str("APPLE_SIGNIN_KEY_ID", ""),
			SignInKey:        e.key("APPLE_SIGNIN_KEY"),
			StoreKeyID:       e.str("APPLE_STORE_KEY_ID", ""),
			StoreIssuer:      e.str("APPLE_STORE_ISSUER_ID", ""),
			StoreKey:         e.key("APPLE_STORE_KEY"),
			Products:         strings.Split(e.str("APPLE_PRODUCTS", "com.maruthgoyal.nines.monthly"), ","),
			PushKeyID:        e.str("APPLE_PUSH_KEY_ID", ""),
			PushKey:          e.key("APPLE_PUSH_KEY"),
			PushURL:          "https://api.push.apple.com",
			PushTestURL:      "https://api.sandbox.push.apple.com",
			OneTrialPerPhone: e.flag("ONE_TRIAL_PER_PHONE"),
			JWKSURL:          "https://appleid.apple.com/auth/keys",
			TokenURL:         "https://appleid.apple.com/auth/token",
			RevokeURL:        "https://appleid.apple.com/auth/revoke",
			PhoneURL:         "https://api.devicecheck.apple.com",
			StoreURL:         "https://api.storekit.itunes.apple.com",
			StoreTestURL:     "https://api.storekit-sandbox.itunes.apple.com",
		},
		Claude: ClaudeConfig{
			Direct:         e.flag("COACH_DIRECT"),
			Key:            e.str("ANTHROPIC_API_KEY", ""),
			BaseURL:        e.str("ANTHROPIC_BASE_URL", "https://api.anthropic.com"),
			Models:         strings.Split(e.str("CLAUDE_MODELS", "claude-opus-5-6,claude-opus-5-5"), ","),
			TrialMicros:    e.dollars("TRIAL_BUDGET_USD", "2"),
			MonthlyMicros:  e.dollars("MONTHLY_BUDGET_USD", "12"),
			TrialDayMicros: e.dollars("TRIAL_DAILY_USD", "5"),
		},
	}
	c.Voice = VoiceConfig{URL: strings.TrimSuffix(e.str("VOICE_URL", ""), "/"), Metadata: GoogleVault.Metadata}
	if c.Voice.URL != "" && !strings.HasPrefix(c.Voice.URL, "https://") {
		e.errs = append(e.errs, errors.New("VOICE_URL must start with https://"))
	}
	if c.DatabaseURL == "" {
		c.DatabaseFile = e.str("DATABASE_URL_FILE", "")
		b, err := os.ReadFile(c.DatabaseFile)
		if c.DatabaseURL = strings.TrimSpace(string(b)); c.DatabaseFile != "" && err != nil {
			e.errs = append(e.errs, fmt.Errorf("DATABASE_URL_FILE: %w", err))
		} else if c.DatabaseURL == "" {
			e.missing = append(e.missing, "DATABASE_URL or DATABASE_URL_FILE")
		}
	}
	// One key from Apple can do all of it.
	if c.Apple.PushKey == nil && c.Apple.PushKeyID == c.Apple.SignInKeyID {
		c.Apple.PushKey = c.Apple.SignInKey
	}
	if !keyless && c.Apple.PushKeyID != "" && c.Apple.PushKey == nil {
		e.missing = append(e.missing, "APPLE_PUSH_KEY")
	}
	if (command == "serve" || command == "look") && c.Claude.Key == "" {
		e.missing = append(e.missing, "ANTHROPIC_API_KEY")
	}
	mb, err := strconv.ParseInt(e.str("DATABASE_ALERT_MB", "400"), 10, 32)
	if err != nil {
		e.errs = append(e.errs, errors.New("DATABASE_ALERT_MB must be a whole number"))
	}
	c.DatabaseAlert = mb << 20
	var keys []string
	if !keyless {
		keys = strings.Split(e.must("MASTER_KEYS"), ",")
	}
	for _, part := range keys {
		id, raw, _ := strings.Cut(part, ":")
		b, err := base64.StdEncoding.DecodeString(raw)
		n, idErr := strconv.ParseUint(id, 10, 8)
		if (part != "" || len(keys) > 1) && (err != nil || idErr != nil || len(b) != 32) {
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
		if !keyless && (c.Apple.SignInKey == nil || c.Apple.TeamID == "" || c.Apple.SignInKeyID == "") {
			e.missing = append(e.missing, "APPLE_SIGNIN_KEY, APPLE_SIGNIN_KEY_ID and APPLE_TEAM_ID")
		}
		if !keyless && (c.Apple.StoreKey == nil || c.Apple.StoreKeyID == "" || c.Apple.StoreIssuer == "") {
			e.missing = append(e.missing, "APPLE_STORE_KEY, APPLE_STORE_KEY_ID and APPLE_STORE_ISSUER_ID")
		}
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
