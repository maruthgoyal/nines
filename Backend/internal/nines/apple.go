package nines

import (
	"context"
	"crypto/ecdsa"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

// appleKeys holds the public keys Apple signs identity tokens with.
type appleKeys struct {
	url    string
	client *http.Client
	mu     sync.Mutex
	keys   map[string]*rsa.PublicKey
	at     time.Time
}

func (a *appleKeys) find(ctx context.Context, id string) (*rsa.PublicKey, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	k, age := a.keys[id], time.Since(a.at)
	// Apple adds keys now and then. An unknown one is worth one look a minute, never one per request.
	if (k == nil && age > time.Minute) || age > 24*time.Hour {
		keys, err := a.fetch(ctx)
		if err == nil {
			a.keys, a.at = keys, time.Now()
			k = keys[id]
		} else if k == nil {
			return nil, err
		}
	}
	if k == nil {
		return nil, errUnknownKey
	}
	return k, nil
}

var errUnknownKey = errors.New("not one of Apple's keys")

func (a *appleKeys) fetch(ctx context.Context) (map[string]*rsa.PublicKey, error) {
	req, err := http.NewRequestWithContext(ctx, "GET", a.url, nil)
	if err != nil {
		return nil, err
	}
	res, err := a.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("Apple's keys: status %d", res.StatusCode)
	}
	var set struct {
		Keys []struct{ Kid, Kty, N, E string }
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&set); err != nil {
		return nil, err
	}
	out := map[string]*rsa.PublicKey{}
	for _, k := range set.Keys {
		n, err1 := base64.RawURLEncoding.DecodeString(k.N)
		e, err2 := base64.RawURLEncoding.DecodeString(k.E)
		if k.Kty == "RSA" && err1 == nil && err2 == nil {
			out[k.Kid] = &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(new(big.Int).SetBytes(e).Int64())}
		}
	}
	if len(out) == 0 {
		return nil, errors.New("Apple sent no keys")
	}
	return out, nil
}

type identity struct {
	jwt.RegisteredClaims
	Nonce  string `json:"nonce"`
	Email  string `json:"email"`
	Events string `json:"events"`
}

var errAppleDown = errors.New("couldn't get Apple's keys")

// identity checks that Apple really signed this for this app.
func (s *Server) identity(ctx context.Context, token string) (identity, error) {
	var id identity
	_, err := jwt.ParseWithClaims(token, &id, func(t *jwt.Token) (any, error) {
		kid, _ := t.Header["kid"].(string)
		k, err := s.keys.find(ctx, kid)
		if err != nil && !errors.Is(err, errUnknownKey) {
			return nil, fmt.Errorf("%w: %w", errAppleDown, err)
		}
		return k, err
	}, jwt.WithValidMethods([]string{"RS256"}), jwt.WithIssuer("https://appleid.apple.com"), jwt.WithAudience(s.cfg.BundleID),
		jwt.WithExpirationRequired(), jwt.WithLeeway(30*time.Second), jwt.WithTimeFunc(s.now))
	return id, err
}

func signES256(key *ecdsa.PrivateKey, kid string, claims jwt.MapClaims) (string, error) {
	t := jwt.NewWithClaims(jwt.SigningMethodES256, claims)
	t.Header["kid"] = kid
	return t.SignedString(key)
}

func (s *Server) appleForm(ctx context.Context, address string, form url.Values) ([]byte, error) {
	now := s.now()
	secret, err := signES256(s.cfg.Apple.SignInKey, s.cfg.Apple.SignInKeyID, jwt.MapClaims{
		"iss": s.cfg.Apple.TeamID, "iat": now.Unix(), "exp": now.Add(5 * time.Minute).Unix(), "aud": "https://appleid.apple.com", "sub": s.cfg.BundleID,
	})
	if err != nil {
		return nil, err
	}
	form.Set("client_id", s.cfg.BundleID)
	form.Set("client_secret", secret)
	req, err := http.NewRequestWithContext(ctx, "POST", address, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	req.Header.Set("content-type", "application/x-www-form-urlencoded")
	res, err := s.out.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil {
		return nil, err
	}
	if res.StatusCode != 200 {
		var e struct{ Error string }
		json.Unmarshal(b, &e)
		return nil, &appleRefusal{res.StatusCode, e.Error}
	}
	return b, nil
}

type appleRefusal struct {
	status int
	code   string
}

func (e *appleRefusal) Error() string { return fmt.Sprintf("Apple said %d %s", e.status, e.code) }

// appleRefreshToken trades the one-time code for the token that's needed later to undo the sign-in.
func (s *Server) appleRefreshToken(ctx context.Context, code string) (string, error) {
	b, err := s.appleForm(ctx, s.cfg.Apple.TokenURL, url.Values{"grant_type": {"authorization_code"}, "code": {code}})
	if err != nil {
		return "", err
	}
	var out struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := json.Unmarshal(b, &out); err != nil || out.RefreshToken == "" {
		return "", errors.New("Apple sent no refresh token")
	}
	return out.RefreshToken, nil
}

func (s *Server) appleRevoke(ctx context.Context, refresh string) error {
	_, err := s.appleForm(ctx, s.cfg.Apple.RevokeURL, url.Values{"token": {refresh}, "token_type_hint": {"refresh_token"}})
	var no *appleRefusal
	if errors.As(err, &no) && (no.code == "invalid_grant" || no.code == "invalid_token") {
		return nil // already undone
	}
	return err
}
