package nines

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"

	"github.com/golang-jwt/jwt/v5"
)

// Apple remembers two yes-or-no marks for each phone and developer, even after the app is deleted or the phone erased.
// The first says that this phone has had its free trial. Nothing here ever learns which phone it is.
// https://developer.apple.com/documentation/devicecheck/accessing-and-modifying-per-device-data

var errBadPhone = errors.New("no good token for this phone")

func (s *Server) phoneHadTrial(ctx context.Context, token string) (bool, error) {
	b, err := s.askAboutPhone(ctx, "/v1/query_two_bits", token, nil)
	if err != nil {
		return false, err
	}
	var marks struct {
		Bit0 bool `json:"bit0"`
	}
	// For a phone without marks, Apple answers with a sentence instead.
	if err := json.Unmarshal(b, &marks); err != nil && !strings.Contains(strings.ToLower(string(b)), "bit state") {
		return false, fmt.Errorf("Apple's answer about a phone: %w", err)
	}
	return marks.Bit0, nil
}

func (s *Server) markPhone(ctx context.Context, token string) error {
	_, err := s.askAboutPhone(ctx, "/v1/update_two_bits", token, map[string]any{"bit0": true, "bit1": false})
	return err
}

func (s *Server) askAboutPhone(ctx context.Context, path, token string, body map[string]any) ([]byte, error) {
	if token == "" || len(token) > 16<<10 {
		return nil, errBadPhone
	}
	now := s.now()
	pass, err := signES256(s.cfg.Apple.SignInKey, s.cfg.Apple.SignInKeyID, jwt.MapClaims{"iss": s.cfg.Apple.TeamID, "iat": now.Unix()})
	if err != nil {
		return nil, err
	}
	if body == nil {
		body = map[string]any{}
	}
	body["device_token"], body["transaction_id"], body["timestamp"] = token, hex.EncodeToString(randomBytes(16)), now.UnixMilli()
	sent, err := json.Marshal(body)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, "POST", s.cfg.Apple.PhoneURL+path, bytes.NewReader(sent))
	if err != nil {
		return nil, err
	}
	req.Header.Set("authorization", "Bearer "+pass)
	req.Header.Set("content-type", "application/json")
	res, err := s.out.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	if err != nil {
		return nil, err
	}
	if res.StatusCode == 400 && strings.Contains(strings.ToLower(string(b)), "device token") {
		return nil, errBadPhone
	}
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("Apple said %d about a phone: %.100q", res.StatusCode, b)
	}
	return b, nil
}
