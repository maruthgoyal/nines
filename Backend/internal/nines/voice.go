package nines

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

// The hands-free coach's voice. The phone sends one line to say, and the sound comes back while ElevenLabs makes it.
// They get the line and nothing about whose it is. Neither the line nor the sound is written down here.
// https://elevenlabs.io/docs/eleven-api/guides/how-to/websockets/realtime-tdd, checked 2026-12-26.

const (
	mostSpoken = 400 // characters. The app's longest line is about half that
	// Millionths of a dollar per character, for Eleven v4 Turbo: https://elevenlabs.io/pricing/api, checked 2026-12-26.
	spokenMicros = 40
)

// VoiceConfig may be empty. Then the phone talks with its own voice.
type VoiceConfig struct {
	Key     string
	ID      string
	Model   string
	BaseURL string
}

func (s *Server) voice(w http.ResponseWriter, r *http.Request, u user) error {
	if u.banned {
		return s.errClosed()
	}
	if u.consent < consentVersion {
		return errConsent
	}
	// The phone's own voice takes over, so it's no reason to wake anyone. What is gets logged by itself.
	off := func(why string, cause error) error {
		s.m.voice.WithLabelValues(why).Inc()
		return &apiError{Status: 529, Type: "voice_unavailable", Message: "The coach's voice is out for a moment.", cause: cause}
	}
	if s.cfg.Voice.Key == "" {
		w.WriteHeader(204)
		return nil
	}
	var in struct {
		Text string `json:"text"`
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&in) != nil {
		return fail(400, "invalid_request_error", "The request couldn't be read.")
	}
	in.Text = strings.TrimSpace(in.Text)
	n := utf8.RuneCountInString(in.Text)
	if n == 0 || n > mostSpoken {
		return fail(400, "invalid_request_error", "That can't be said in one go.")
	}
	cost := int64(n) * spokenMicros
	hold, trial, err := s.reserve(r.Context(), u.id, cost)
	if err != nil {
		return err
	}
	sent := false
	defer func() {
		if !sent {
			cost = 0
		}
		ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 10*time.Second)
		defer cancel()
		if err := s.settleOnce(ctx, u.id, hold, trial, tokens{}, cost, false); err != nil {
			s.log.Error("usage not saved", "user", u.id, "cost_micros", cost, "error", err.Error())
		}
		s.m.voiceCost.Add(float64(cost) / 1e6)
		note(r.Context(), "cost_micros", cost)
	}()

	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	start := time.Now()
	q := url.Values{"model_id": {s.cfg.Voice.Model}, "output_format": {"pcm_24000"}}
	line, res, err := websocket.Dial(ctx, s.cfg.Voice.BaseURL+"/v1/text-to-dialogue/stream-input?"+q.Encode(),
		&websocket.DialOptions{HTTPClient: s.claude, HTTPHeader: http.Header{"xi-api-key": {s.cfg.Voice.Key}}})
	if err != nil {
		if r.Context().Err() != nil {
			return err
		}
		if res != nil && res.StatusCode >= 400 && res.StatusCode < 500 && res.StatusCode != 429 {
			s.log.Error("ElevenLabs turns the server away. Check the key and the plan.", "status", res.StatusCode)
			return off("our_account", nil)
		}
		return off("unreachable", errors.New("no line to ElevenLabs"))
	}
	defer line.CloseNow()
	line.SetReadLimit(4 << 20)
	id := s.cfg.Voice.ID
	for _, m := range []any{
		map[string]any{"voices": []string{id}},
		map[string]any{"inputs": []any{map[string]any{"text": in.Text, "voice_id": id, "new_turn": true}}},
		map[string]any{"close_socket": true},
	} {
		if err := wsjson.Write(ctx, line, m); err != nil {
			return off("broke_off", errors.New("ElevenLabs hung up"))
		}
		sent = true
	}

	rc, began := http.NewResponseController(w), false
	for {
		var m struct {
			Audio   []byte          `json:"audio"`
			Final   bool            `json:"final"`
			IsFinal bool            `json:"is_final"`
			Error   json.RawMessage `json:"error"`
		}
		err := wsjson.Read(ctx, line, &m)
		if len(m.Audio) > 0 {
			if !began {
				began = true
				s.m.voiceFirst.Observe(time.Since(start).Seconds())
				w.Header().Set("content-type", "audio/pcm;rate=24000")
				w.Header().Set("cache-control", "no-store")
				w.WriteHeader(200)
			}
			rc.SetWriteDeadline(time.Now().Add(10 * time.Second))
			if _, err := w.Write(m.Audio); err != nil {
				return nil
			}
			rc.Flush()
		}
		wrong := len(m.Error) > 0 && string(m.Error) != "null"
		done := m.Final || m.IsFinal || (err != nil && websocket.CloseStatus(err) == websocket.StatusNormalClosure)
		switch {
		case r.Context().Err() != nil:
			return nil // they moved on
		case wrong || (err != nil && !done) || (done && !began):
			// Their words can quote the line, so only the kind is kept.
			if quota := strings.Contains(strings.ToLower(string(m.Error)), "quota") || (err != nil && strings.Contains(strings.ToLower(err.Error()), "quota")); quota {
				s.log.Error("ElevenLabs has stopped talking: the plan's credits are used up.")
			}
			if began {
				// Cut the reply short instead of ending it well, so the phone doesn't keep half a line.
				s.m.voice.WithLabelValues("broke_off").Inc()
				panic(http.ErrAbortHandler)
			}
			return off("failed", fmt.Errorf("ElevenLabs stopped with %d", websocket.CloseStatus(err)))
		case done:
			s.m.voice.WithLabelValues("ok").Inc()
			return nil
		}
	}
}
