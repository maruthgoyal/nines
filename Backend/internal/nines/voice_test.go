package nines

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

// speaker stands in for ElevenLabs. It says the frames it's given, then ends the way it's told.
type speaker struct {
	mu     sync.Mutex
	heard  []string
	keys   []string
	frames []any
	status int
}

func (s *speaker) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.keys = append(s.keys, r.Header.Get("xi-api-key")+" "+r.URL.String())
	if s.status != 0 {
		w.WriteHeader(s.status)
		return
	}
	c, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	defer c.CloseNow()
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()
	for range 3 {
		var m json.RawMessage
		if wsjson.Read(ctx, c, &m) != nil {
			return
		}
		s.heard = append(s.heard, string(m))
	}
	for _, f := range s.frames {
		wsjson.Write(ctx, c, f)
	}
	c.Close(websocket.StatusNormalClosure, "")
}

func (s *speaker) will(status int, frames ...any) {
	s.mu.Lock()
	s.status, s.frames = status, frames
	s.mu.Unlock()
}

func TestSayingALine(t *testing.T) {
	el := &speaker{}
	at := httptest.NewServer(el)
	defer at.Close()
	w := newWorld(t, func(c *Config) {
		c.Voice = VoiceConfig{Key: "el-secret", ID: "v1", Model: "eleven_v4_turbo", BaseURL: at.URL}
	})
	p := w.person("sam")
	const line = "Marked bench press. 8 reps."
	say := func(text string) answer {
		return w.send("POST", "/v1/voice", p.token, map[string]string{"text": text}, nil)
	}

	sound := func(s string) any { return map[string]any{"audio": []byte(s)} }
	el.will(0, sound("one "), sound("two"), map[string]any{"is_final": true})
	a := say(line)
	want(t, "status", a.status, 200)
	want(t, "sound", a.body, "one two")
	all := strings.Join(append(el.heard, el.keys...), "\n")
	if !strings.Contains(all, line) || !strings.Contains(all, "el-secret") || !strings.Contains(all, "model_id=eleven_v4_turbo") || !strings.Contains(all, "output_format=pcm_24000") {
		t.Fatal(all)
	}
	var id string
	must(t, w.owner.QueryRow(context.Background(), `select id::text from users`).Scan(&id))
	if strings.Contains(all, id) || strings.Contains(all, "sam") {
		t.Fatal("ElevenLabs shouldn't learn who it is", all)
	}
	want(t, "cost", w.one(`select trial_micros from users`), int64(len(line)*spokenMicros))
	want(t, "replies", w.one(`select requests from usage_days`), 0)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)

	// Ends without saying so, which is fine once there was sound.
	el.will(0, sound("one"))
	want(t, "body", say(line).body, "one")

	// Nothing came, or something went wrong: the phone's own voice says it.
	el.will(0)
	want(t, "silence", say(line).status, 529)
	el.will(0, map[string]any{"error": "quota_exceeded: " + line})
	want(t, "no credits", say(line).status, 529)
	el.will(401)
	want(t, "a bad key", say(line).status, 529)
	el.will(500)
	want(t, "down", say(line).status, 529)

	// It breaks off halfway: the phone has to notice.
	el.will(0, sound("half"), map[string]any{"error": line})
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
	w.sql(`update users set trial_micros = 5000000`)
	want(t, "used up", say(line).status, 402)
	if strings.Contains(w.logs.String(), "Marked") || strings.Contains(w.logs.String(), "el-secret") {
		t.Error("the log holds the line or the key")
	}
}

func TestNoVoiceWithoutAKey(t *testing.T) {
	w := newWorld(t)
	a := w.send("POST", "/v1/voice", w.person("sam").token, map[string]string{"text": "Hi"}, nil)
	want(t, "status", a.status, 204)
	if strings.Contains(w.logs.String(), `"level":"ERROR"`) {
		t.Error("that isn't an error", w.logs.String())
	}
}
