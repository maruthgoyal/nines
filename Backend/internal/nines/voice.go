package nines

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// The hands-free coach's voice. The phone sends one line to say, and the sound comes back while our own machine makes it
// (Voice/serve.py). It gets the line and nothing about whose it is. Neither the line nor the sound is written down.

const mostSpoken = 400 // characters. The app's longest line is about half that

// VoiceConfig may be empty. Then the phone talks with its own voice.
type VoiceConfig struct {
	URL      string // where the voice lives
	Metadata string // Google's address for proving that this is our server
}

// voicePass is Google's signed word that this is our server, good for an hour. So there's no secret to keep on either side.
type voicePass struct {
	mu    sync.Mutex
	value string
	until time.Time
}

func (s *Server) voicePass(ctx context.Context) (string, error) {
	p := &s.voiced
	p.mu.Lock()
	defer p.mu.Unlock()
	if s.now().Before(p.until) {
		return p.value, nil
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, "GET", s.cfg.Voice.Metadata+"/instance/service-accounts/default/identity?format=full&audience="+url.QueryEscape(s.cfg.Voice.URL), nil)
	if err != nil {
		return "", err
	}
	r.Header.Set("Metadata-Flavor", "Google")
	res, err := s.out.Do(r)
	if err != nil {
		return "", err
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, 8192))
	if err != nil {
		return "", err
	}
	if res.StatusCode != 200 {
		return "", fmt.Errorf("no pass: Google said %d", res.StatusCode)
	}
	p.value, p.until = strings.TrimSpace(string(b)), s.now().Add(45*time.Minute)
	return p.value, nil
}

func (s *Server) voice(w http.ResponseWriter, r *http.Request, u user) error {
	if u.banned {
		return s.errClosed()
	}
	if u.consent < consentVersion {
		return errConsent
	}
	if s.cfg.Voice.URL == "" {
		w.WriteHeader(204)
		return nil
	}
	if wait := s.spoken.take(u.id); wait > 0 {
		return tooMany(wait)
	}
	var in struct {
		Text string `json:"text"`
	}
	if err := readJSON(w, r, 4096, &in); err != nil {
		return err
	}
	in.Text = strings.TrimSpace(in.Text)
	if n := utf8.RuneCountInString(in.Text); n == 0 || n > mostSpoken {
		return fail(400, "invalid_request_error", "That can't be said in one go.")
	}
	// The phone's own voice takes over, so it's no reason to wake anyone.
	off := func(why string, cause error) error {
		s.m.voice.WithLabelValues(why).Inc()
		return &apiError{Status: 529, Type: "voice_unavailable", Message: "The coach's voice is out for a moment.", cause: cause}
	}

	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	start := time.Now()
	pass, err := s.voicePass(ctx)
	if err != nil {
		return off("no_pass", err)
	}
	body, err := json.Marshal(in)
	if err != nil {
		return err
	}
	ask, err := http.NewRequestWithContext(ctx, "POST", s.cfg.Voice.URL+"/say", bytes.NewReader(body))
	if err != nil {
		return err
	}
	ask.Header.Set("authorization", "Bearer "+pass)
	ask.Header.Set("content-type", "application/json")
	res, err := s.claude.Do(ask)
	if err != nil {
		if r.Context().Err() != nil {
			return nil // they moved on
		}
		return off("unreachable", errors.New("the voice doesn't answer"))
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return off("turned_away", fmt.Errorf("the voice said %d", res.StatusCode))
	}

	rc, began, piece := http.NewResponseController(w), false, make([]byte, 9600)
	for {
		n, err := io.ReadAtLeast(res.Body, piece, 1)
		if n > 0 {
			if !began {
				began = true
				s.m.voiceFirst.Observe(time.Since(start).Seconds())
				w.Header().Set("content-type", "audio/pcm;rate=24000")
				w.Header().Set("cache-control", "no-store")
				w.WriteHeader(200)
			}
			rc.SetWriteDeadline(time.Now().Add(10 * time.Second))
			if _, err := w.Write(piece[:n]); err != nil {
				return nil
			}
			rc.Flush()
		}
		switch {
		case err == nil:
		case r.Context().Err() != nil:
			return nil
		case !began:
			return off("silent", errors.New("the voice said nothing"))
		case err == io.EOF:
			s.m.voice.WithLabelValues("ok").Inc()
			return nil
		default:
			// Cut the reply short instead of ending it well, so the phone doesn't keep half a line.
			s.m.voice.WithLabelValues("broke_off").Inc()
			panic(http.ErrAbortHandler)
		}
	}
}
