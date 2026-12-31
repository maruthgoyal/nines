package nines

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

// speaker stands in for the machine with the voice, and for Google's word on who's asking.
type speaker struct {
	mu     sync.Mutex
	heard  []string
	passes int
	say    http.HandlerFunc
}

func (s *speaker) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if strings.HasPrefix(r.URL.Path, "/instance/") {
		s.passes++
		io.WriteString(w, "pass for "+r.URL.Query().Get("audience")+"\n")
		return
	}
	b, _ := io.ReadAll(r.Body)
	s.heard = append(s.heard, r.URL.Path+" "+r.Header.Get("authorization")+" "+string(b))
	s.say(w, r)
}

func (s *speaker) will(say http.HandlerFunc) {
	s.mu.Lock()
	s.say = say
	s.mu.Unlock()
}

func TestSayingALine(t *testing.T) {
	voice := &speaker{}
	at := httptest.NewServer(voice)
	defer at.Close()
	w := newWorld(t, func(c *Config) { c.Voice = VoiceConfig{URL: at.URL, Metadata: at.URL} })
	p := w.person("sam")
	const line = "Marked bench press. 8 reps."
	say := func(text string) answer {
		return w.send("POST", "/v1/voice", p.token, map[string]string{"text": text}, nil)
	}

	voice.will(func(w http.ResponseWriter, _ *http.Request) {
		io.WriteString(w, "one ")
		w.(http.Flusher).Flush()
		io.WriteString(w, "two")
	})
	a := say(line)
	want(t, "status", a.status, 200)
	want(t, "sound", a.body, "one two")
	want(t, "asked", voice.heard[0], `/say Bearer pass for `+at.URL+` {"text":"`+line+`"}`)
	say(line)
	want(t, "passes", voice.passes, 1)

	// Whatever goes wrong before the first sound, the phone's own voice says it.
	voice.will(func(http.ResponseWriter, *http.Request) {})
	want(t, "silence", say(line).status, 529)
	voice.will(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(503) })
	want(t, "busy", say(line).status, 529)

	// It breaks off halfway: the phone has to notice.
	voice.will(func(w http.ResponseWriter, _ *http.Request) {
		io.WriteString(w, "half")
		w.(http.Flusher).Flush()
		panic(http.ErrAbortHandler)
	})
	req, _ := http.NewRequest("POST", w.url+"/v1/voice", strings.NewReader(`{"text":"`+line+`"}`))
	req.Header.Set("authorization", "Bearer "+p.token)
	res, err := http.DefaultClient.Do(req)
	must(t, err)
	if _, err := io.ReadAll(res.Body); err == nil {
		t.Error("half a line looked like a whole one")
	}

	want(t, "empty", say(" ").status, 400)
	want(t, "too long", say(strings.Repeat("a", mostSpoken+1)).status, 400)
	want(t, "stranger", w.send("POST", "/v1/voice", "", map[string]string{"text": line}, nil).status, 401)
	voice.will(func(w http.ResponseWriter, _ *http.Request) { io.WriteString(w, "ok") })
	last := 0
	for range 80 {
		last = say(line).status
	}
	want(t, "far too many", last, 429)
	at.Close()
	want(t, "gone", w.send("POST", "/v1/voice", w.person("kim").token, map[string]string{"text": line}, nil).status, 529)
	if strings.Contains(w.logs.String(), "Marked") || strings.Contains(w.logs.String(), "pass for") {
		t.Error("the log holds the line or the pass")
	}
}

func TestNoVoice(t *testing.T) {
	w := newWorld(t)
	want(t, "status", w.send("POST", "/v1/voice", w.person("sam").token, map[string]string{"text": "Hi"}, nil).status, 204)
}
