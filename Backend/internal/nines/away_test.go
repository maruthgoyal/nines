package nines

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// iphone stands in for Apple's push service.
type iphone struct {
	mu     sync.Mutex
	got    []map[string]any
	asked  []*http.Request
	status int
	reason string
}

func (p *iphone) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	p.mu.Lock()
	defer p.mu.Unlock()
	var in map[string]any
	json.NewDecoder(r.Body).Decode(&in)
	p.got, p.asked = append(p.got, in), append(p.asked, r)
	if p.status != 0 {
		w.WriteHeader(p.status)
		fmt.Fprintf(w, `{"reason":%q}`, p.reason)
	}
}

func says(text, next, note string) http.HandlerFunc {
	b, _ := json.Marshal(awayAnswer{text, next, note})
	piece, _ := json.Marshal(string(b))
	return func(rw http.ResponseWriter, r *http.Request) {
		event(rw, "message_start", `{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":5000,"output_tokens":1}}}`)
		event(rw, "content_block_start", `{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}`)
		event(rw, "content_block_delta", `{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":`+string(piece)+`}}`)
		event(rw, "message_delta", `{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":200}}`)
		event(rw, "message_stop", `{"type":"message_stop"}`)
	}
}

type awayWorld struct {
	*world
	apns *iphone
	p    phone
	now  time.Time
	have []string
	used time.Time
}

// newAway is someone in Berlin with the app closed since 9:00 on a summer's day.
func newAway(t *testing.T, change ...func(*Config)) *awayWorld {
	a := &awayWorld{apns: &iphone{}}
	push := httptest.NewServer(a.apns)
	t.Cleanup(push.Close)
	a.world = newWorld(t, append([]func(*Config){func(c *Config) {
		c.Apple.PushKey, c.Apple.PushKeyID, c.Apple.PushURL, c.Apple.PushTestURL = c.Apple.SignInKey, "K1", push.URL, push.URL+"/test"
	}}, change...)...)
	a.p = a.person("ana")
	a.at("09:00")
	a.used = a.now
	return a
}

// at moves the clock to a time in Berlin, on the first day or some days later.
func (a *awayWorld) at(clock string, days ...int) {
	zone, _ := time.LoadLocation("Europe/Berlin")
	t, err := time.ParseInLocation("2006-01-02 15:04", "2030-07-01 "+clock, zone)
	must(a.t, err)
	for _, d := range days {
		t = t.AddDate(0, 0, d)
	}
	a.now = t
	a.s.now = func() time.Time { return t }
	// Sessions run on the database's clock, which doesn't move.
}

func (a *awayWorld) letter(change func(map[string]any)) answer {
	l := map[string]any{"used": a.used, "zone": "Europe/Berlin", "wanted": true, "model": "claude-opus-5-6", "effort": "medium", "version": "2023-06-01",
		"betas": "server-side-fallback-2026-07-01", "system": "You're a coach.", "context": "secret knee hurts", "busy": false,
		"push": map[string]any{"token": strings.Repeat("ab", 32), "sandbox": false, "sound": "message.caf"}, "have": a.have}
	if change != nil {
		change(l)
	}
	return a.send("PUT", "/v1/away", a.p.token, l, nil)
}

func (a *awayWorld) look() (texted int) {
	a.t.Helper()
	before := len(a.apns.got)
	must(a.t, a.s.Look(context.Background()))
	return len(a.apns.got) - before
}

func (a *awayWorld) asks() int { a.mu.Lock(); defer a.mu.Unlock(); return len(a.claudeIn) }

func (a *awayWorld) next() string {
	var t *time.Time
	must(a.t, a.s.db.QueryRow(context.Background(), `select next_at from away`).Scan(&t))
	if t == nil {
		return "never"
	}
	return t.In(a.now.Location()).Format("2 15:04")
}

func TestTheCoachTextsFirst(t *testing.T) {
	a := newAway(t)
	want(t, "taken", a.letter(nil).status, 200)
	want(t, "first look", a.next(), "1 12:00")
	a.setClaude(says("Walk before **lunch**?", "2030-07-01T17:30", "Move the run"))
	a.at("11:59")
	want(t, "not yet", a.look(), 0)
	a.at("12:10")
	want(t, "texts", a.look(), 1)
	want(t, "when it wanted", a.next(), "1 17:30")

	aps := a.apns.got[0]["aps"].(map[string]any)
	want(t, "words", aps["alert"].(map[string]any)["body"], any("Walk before lunch?"))
	want(t, "sound", aps["sound"], any("message.caf"))
	r := a.apns.asked[0]
	want(t, "address", r.URL.Path, "/3/device/"+strings.Repeat("ab", 32))
	want(t, "for the app", r.Header.Get("apns-topic"), "com.maruthgoyal.nines")
	has(t, "asked about", fmt.Sprint(a.claudeIn[0]["messages"]), "secret knee hurts")
	has(t, "their time", fmt.Sprint(a.claudeIn[0]["messages"]), "Monday 1 July 2030, 12:10")
	want(t, "beta", a.headers[0].Get("anthropic-beta"), "server-side-fallback-2026-07-01")
	want(t, "counted as the trial's", a.one(`select trial_micros from users`), 24000)

	// The phone gets it with its note until it says that it has it.
	var out struct{ Texts []awayText }
	must(t, json.Unmarshal([]byte(a.letter(nil).body), &out))
	want(t, "waiting", len(out.Texts), 1)
	want(t, "note", out.Texts[0].Note, "Move the run")
	want(t, "same text", out.Texts[0].ID, a.apns.got[0]["coach"].(map[string]any)["id"].(string))
	a.have = []string{out.Texts[0].ID}
	has(t, "taken in", a.letter(nil).body, `"texts":[]`)

	has(t, "what it cost is logged", a.logs.String(), `"tokens":{"cache_read":`)

	// Nothing readable is kept, and nothing is logged.
	for _, secret := range []string{"knee", "lunch", strings.Repeat("ab", 32)} {
		want(t, "in the database: "+secret, a.one(`select count(*) from away where position(convert_to($1, 'UTF8') in letter || book) > 0`, secret), 0)
		if strings.Contains(a.logs.String(), secret) {
			t.Errorf("%q is in the log", secret)
		}
	}
	has(t, "in their export", a.send("GET", "/v1/account/export", a.p.token, nil, nil).body, "secret knee hurts")
	want(t, "signed out", a.send("POST", "/v1/auth/signout", a.p.token, nil, nil).status, 204)
	want(t, "no more texts", a.one(`select count(*) from away`), 0)
	a.s.now = time.Now // Apple's sign-in has to be fresh
	a.p = a.person("ana")
	a.letter(nil)
	want(t, "off", a.send("DELETE", "/v1/away", a.p.token, nil, nil).status, 204)
	want(t, "gone", a.one(`select count(*) from away`), 0)
}

func TestTheCoachKnowsWhenToStayQuiet(t *testing.T) {
	quiet := func(name string, set func(*awayWorld), asks int, next string) {
		t.Run(name, func(t *testing.T) {
			a := newAway(t)
			a.setClaude(says("Hey!", "", ""))
			a.letter(nil)
			a.sql(`update away set next_at = $1`, a.now)
			set(a)
			want(t, "texts", a.look(), 0)
			want(t, "asks", a.asks(), asks)
			want(t, "next", a.next(), next)
		})
	}
	quiet("in their hand", func(a *awayWorld) { a.at("09:10") }, 0, "1 09:20")
	quiet("at night", func(a *awayWorld) { a.at("22:30") }, 0, "2 07:30")
	quiet("before breakfast", func(a *awayWorld) { a.at("05:00", 1) }, 0, "2 07:30")
	quiet("training", func(a *awayWorld) {
		a.letter(func(l map[string]any) { l["busy"] = true })
		a.sql(`update away set next_at = $1`, a.now)
		a.at("10:00")
	}, 0, "1 10:45")
	quiet("gone for weeks", func(a *awayWorld) { a.at("12:00", 15) }, 0, "never")
	quiet("trial used up", func(a *awayWorld) { a.sql(`update users set trial_micros = 2000000`); a.at("12:00") }, 0, "never")
	quiet("turned off", func(a *awayWorld) { a.letter(func(l map[string]any) { l["wanted"] = false }); a.at("12:00") }, 0, "never")
	quiet("no address", func(a *awayWorld) { a.letter(func(l map[string]any) { delete(l, "push") }); a.at("12:00") }, 0, "never")
	quiet("nothing to say", func(a *awayWorld) { a.setClaude(says("", "2030-07-01T12:05", "")); a.at("12:00") }, 1, "1 12:45")
	quiet("closed account", func(a *awayWorld) { a.sql(`update users set banned_at = now()`); a.at("12:00") }, 0, "1 09:00")
	quiet("a phone without the app", func(a *awayWorld) {
		a.setClaude(says("", "yesterday", ""))
		a.at("21:00")
	}, 1, "2 07:30")
}

func TestLooksAreFewAndTextsFewer(t *testing.T) {
	a := newAway(t)
	a.setClaude(says("Hey!", "", ""))
	a.letter(nil)
	day := func(days int) (asks, texts int) {
		before := a.asks()
		for h := 7; h < 22; h++ {
			for _, m := range []string{"00", "20", "40"} {
				a.at(fmt.Sprintf("%02d:%s", h, m), days)
				texts += a.look()
			}
		}
		return a.asks() - before, texts
	}
	asks, _ := day(1)
	want(t, "a trial gets one look a day", asks, 1)
	a.sql(`update users set free_until = $1`, a.now.AddDate(1, 0, 0))
	a.used = a.now
	a.letter(nil)
	asks, texts := day(2) // each costs 2.4 cents, and a day has 10
	want(t, "a plan gets a few", asks, 5)
	want(t, "texts", texts, textsADay)
	asks, _ = day(5)
	want(t, "one a day after two days away", asks, 1)
}

func TestWhenTextingGoesWrong(t *testing.T) {
	a := newAway(t)
	a.letter(nil)
	a.setClaude(func(rw http.ResponseWriter, r *http.Request) {
		http.Error(rw, `{"error":{"type":"overloaded_error"}}`, 529)
	})
	a.at("12:00")
	want(t, "Claude is down", a.look(), 0)
	want(t, "soon again", a.next(), "1 12:20")
	a.at("12:20")
	a.look()
	want(t, "then later", a.next(), "1 13:00")
	a.setClaude(reply(tokens{Input: 1000, Output: 500}))
	a.at("13:00")
	want(t, "not what was asked for", a.look(), 0)

	a.setClaude(says("Hey!", "", ""))
	a.apns.status, a.apns.reason = 410, "Unregistered"
	a.sql(`update away set looks_micros = 0, looks_day = null, failures = 0, next_at = $1`, a.now)
	want(t, "tries once", a.look(), 1)
	want(t, "that phone is gone", a.next(), "never")
	has(t, "the app still gets it", a.letter(nil).body, "Hey!")

	// They open the app while the coach is thinking.
	a.apns.status = 0
	a.at("18:00")
	a.sql(`update away set looks_micros = 0, looks_day = null, book = null, next_at = $1`, a.now)
	a.setClaude(func(rw http.ResponseWriter, r *http.Request) {
		io.Copy(io.Discard, r.Body)
		a.used = a.now
		a.letter(nil)
		says("Too late", "", "")(rw, r)
	})
	want(t, "says nothing", a.look(), 0)
	has(t, "keeps nothing", a.letter(nil).body, `"texts":[]`)
}

func TestLettersThatMakeNoSense(t *testing.T) {
	a := newAway(t)
	for name, change := range map[string]func(map[string]any){
		"zone":    func(l map[string]any) { l["zone"] = "../etc/passwd" },
		"no zone": func(l map[string]any) { l["zone"] = "" },
		"address": func(l map[string]any) { l["push"] = map[string]any{"token": "../../evil" + strings.Repeat("a", 40)} },
		"version": func(l map[string]any) { l["version"] = "" },
	} {
		want(t, name, a.letter(change).status, 400)
	}
	want(t, "too long", a.letter(func(l map[string]any) { l["context"] = strings.Repeat("x", mostLetter) }).status, 413)
	// A model this server doesn't offer costs nothing.
	a.letter(func(l map[string]any) { l["model"] = "claude-dear-1" })
	a.at("12:00")
	want(t, "another model", a.look(), 0)
	want(t, "never asked", a.asks(), 0)
}

func TestWithoutAKeyForApple(t *testing.T) {
	off := newAway(t, func(c *Config) { c.Apple.PushKeyID = "" })
	has(t, "says that it can't", off.letter(nil).body, `"push":false`)
	off.at("13:00")
	want(t, "and doesn't", off.look()+off.asks(), 0)
}
