package nines

import (
	"context"
	"encoding/json"
	"fmt"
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

type awayWorld struct {
	*world
	apns *iphone
	p    phone
	now  time.Time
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

func (a *awayWorld) wants(change map[string]any) answer {
	in := map[string]any{"token": strings.Repeat("ab", 32), "sandbox": false, "zone": "Europe/Berlin"}
	for k, v := range change {
		in[k] = v
	}
	return a.send("PUT", "/v1/nudge", a.p.token, in, nil)
}

func (a *awayWorld) look() int {
	a.t.Helper()
	before := len(a.apns.got)
	must(a.t, a.s.Look(context.Background()))
	return len(a.apns.got) - before
}

func (a *awayWorld) next() string {
	var t time.Time
	if a.one(`select count(*) from nudges`) == 0 {
		return "never"
	}
	must(a.t, a.s.db.QueryRow(context.Background(), `select next_at from nudges`).Scan(&t))
	return t.In(a.now.Location()).Format("2 15:04")
}

func TestAPhoneIsWokenAtTheRightMoments(t *testing.T) {
	a := newAway(t)
	has(t, "it can", a.wants(nil).body, `"push":true`)
	want(t, "three hours on", a.next(), "1 12:00")
	want(t, "not yet", a.look(), 0)
	a.at("12:10")
	want(t, "now", a.look(), 1)
	want(t, "once", a.look(), 0)
	want(t, "and later again", a.next(), "1 15:10")
	b, _ := json.Marshal(a.apns.got[0])
	want(t, "says nothing", string(b), `{"aps":{"content-available":1},"look":true}`)
	h := a.apns.asked[0].Header
	want(t, "silent", h.Get("apns-push-type")+h.Get("apns-priority"), "background5")

	a.wants(map[string]any{"next": a.now.Add(5 * time.Hour)})
	want(t, "when the coach asked for", a.next(), "1 17:10")
	a.at("21:00")
	a.look()
	want(t, "never at night", a.next(), "2 07:30")
	a.at("23:30")
	a.sql(`update nudges set next_at = $1`, a.now)
	want(t, "not even when it's due", a.look(), 0)
	want(t, "but in the morning", a.next(), "2 07:30")

	a.at("12:00", 15)
	want(t, "gone for two weeks", a.look(), 0)
	want(t, "address unreadable", a.one(`select count(*) from nudges where position('abab'::bytea in token) > 0`), 0)
	a.send("DELETE", "/v1/nudge", a.p.token, nil, nil)
	want(t, "turned off", a.next(), "never")
}

func TestWhenNudgingGoesWrong(t *testing.T) {
	a := newAway(t)
	for name, change := range map[string]map[string]any{
		"zone": {"zone": "../etc/passwd"}, "no zone": {"zone": ""}, "address": {"token": "../../evil" + strings.Repeat("a", 40)},
	} {
		want(t, name, a.wants(change).status, 400)
	}
	a.wants(map[string]any{"sandbox": true})
	a.at("12:00")
	a.apns.status, a.apns.reason = 503, "Shutdown"
	want(t, "Apple is down", a.look(), 1)
	want(t, "test service", strings.HasPrefix(a.apns.asked[0].URL.Path, "/test/"), true)
	want(t, "later again", a.next(), "1 15:00")
	a.at("15:00")
	a.apns.status, a.apns.reason = 410, "Unregistered"
	a.look()
	want(t, "that phone is gone", a.next(), "never")
}

func TestWithoutAKeyForApple(t *testing.T) {
	off := newAway(t, func(c *Config) { c.Apple.PushKeyID = "" })
	has(t, "says that it can't", off.wants(nil).body, `"push":false`)
	off.at("13:00")
	want(t, "and doesn't", off.look(), 0)
	// The version before this one still sends how things stand.
	has(t, "old app", off.send("PUT", "/v1/away", off.p.token, map[string]any{"context": "secret"}, nil).body, `"push":false`)
}

// MARK: The phone talks to Claude

func (p phone) start(w *world) (answer, string) {
	a := w.send("POST", "/v1/coach/start", p.token, coachStart{"claude-opus-5-6", 10_000, 32_000}, nil)
	var in coachStarted
	json.Unmarshal([]byte(a.body), &in)
	return a, in.ID
}

func TestAReplyFromThePhoneIsCountedOnce(t *testing.T) {
	w := newWorld(t)
	p, other := w.person("ana"), w.person("bo")
	a, id := p.start(w)
	want(t, "may ask", a.status, 200)
	has(t, "who it is to Anthropic", a.body, w.s.anthropicID(p.account().ID))
	want(t, "set aside", w.one(`select micros from usage_holds`), 10_000*8+32_000*20)
	done := func(who phone, use map[string]any) int {
		return w.send("POST", "/v1/coach/done", who.token, map[string]any{"id": id, "model": "claude-opus-5-6", "usage": use}, nil).status
	}
	use := map[string]any{"input_tokens": 1000, "output_tokens": 500, "service_tier": "standard"}
	want(t, "someone else's", done(other, use), 204)
	want(t, "not counted for them", w.one(`select sum(trial_micros)::bigint from users`), 0)
	want(t, "less than nothing", done(p, map[string]any{"input_tokens": -5}), 400)
	// The phone was offline for a day.
	w.sql(`update usage_holds set expires_at = now() - interval '1 day'`)
	w.s.housekeeping(context.Background())
	want(t, "done", done(p, use), 204)
	want(t, "said twice", done(p, use), 204)
	want(t, "cost", w.one(`select sum(trial_micros)::bigint from users`), 1000*4+500*20)
	want(t, "all trials", w.one(`select micros from trial_days`), 14_000)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
}

func TestThePhoneIsToldToStop(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	for name, in := range map[string]coachStart{"model": {"claude-dear-1", 1, 1}, "too much": {"claude-opus-5-6", 1, 64_000}, "less than nothing": {"claude-opus-5-6", -1, 1}} {
		want(t, name, w.send("POST", "/v1/coach/start", p.token, in, nil).status, 400)
	}
	w.sql(`update users set trial_micros = $1`, w.s.cfg.Claude.TrialMicros)
	a, _ := p.start(w)
	want(t, "used up", a.status, 402)
	w.sql(`update users set trial_micros = 0, banned_at = now()`)
	a, _ = p.start(w)
	want(t, "closed", a.status, 403)
	w.sql(`update users set banned_at = null, consent_version = 0`)
	a, _ = p.start(w)
	has(t, "hasn't agreed", a.body, "consent_required")
}

// MARK: Locked backups

func TestOnlyThePhoneCanReadALockedBackup(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	push := func(lock, kind string) answer {
		return w.send("POST", "/v1/sync/push", p.token, map[string]any{"lock": lock, "changes": []record{{Kind: kind, Key: "f00d", Payload: json.RawMessage(`"c2NyYW1ibGVk"`)}}}, nil)
	}
	want(t, "before there was a lock", push("", "food").status, 200)
	want(t, "readable under a lock", push("0123456789abcdef", "food").status, 400)
	want(t, "no such name", push("mine", lockedKind).status, 400)
	want(t, "locked", push("0123456789abcdef", lockedKind).status, 200)
	want(t, "known to the next phone", w.person("ana").account().Lock, "0123456789abcdef")
	want(t, "another key", push("fedcba9876543210", lockedKind).status, 409)
	want(t, "an old app", push("", "food").status, 400)
	want(t, "what's there", w.one(`select count(*) from records`), 2)
	rev := p.account().Rev
	want(t, "starting over", w.send("DELETE", "/v1/sync", p.token, nil, nil).status, 200)
	want(t, "nothing left", w.one(`select count(*) from records`), 0)
	want(t, "with a new key", push("fedcba9876543210", lockedKind).status, 200)
	want(t, "numbers go on", p.account().Rev, rev+1)
}

func TestATestPushGoesToOnePhoneAtAnyHour(t *testing.T) {
	a := newAway(t)
	a.wants(nil)
	a.at("23:30")
	id, before := a.p.account().ID, a.next()
	must(t, a.s.Hello(context.Background(), id))
	want(t, "sent", len(a.apns.got), 1)
	h := a.apns.asked[0].Header
	want(t, "kind", h.Get("apns-push-type")+h.Get("apns-priority"), "alert10")
	has(t, "words", fmt.Sprint(a.apns.got[0]), "Test push")
	want(t, "the next nudge", a.next(), before)
	want(t, "a stranger", a.s.Hello(context.Background(), "nobody") != nil, true)
	want(t, "nothing more", len(a.apns.got), 1)
	a.apns.status, a.apns.reason = 410, "Unregistered"
	want(t, "a phone that's gone", a.s.Hello(context.Background(), id) != nil, true)
}
