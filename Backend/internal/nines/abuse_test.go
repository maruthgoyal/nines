package nines

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

// admin opens the admin page the way the login in front of it would.
type admin struct {
	w   *world
	url string
}

func (w *world) admin() admin {
	cfg := w.s.cfg
	cfg.MasterKeys = nil
	page := New(cfg, w.as("nines_admin"), w.s.log)
	page.now = func() time.Time { return w.s.now() }
	s := httptest.NewServer(page.Admin())
	w.t.Cleanup(s.Close)
	return admin{w, s.URL}
}

func (a admin) do(method, path string, form url.Values, headers map[string]string) (int, string) {
	a.w.t.Helper()
	r, err := http.NewRequest(method, a.url+path, strings.NewReader(form.Encode()))
	must(a.w.t, err)
	r.Header.Set("X-Goog-Authenticated-User-Email", "accounts.google.com:owner@example.com")
	if form != nil {
		r.Header.Set("content-type", "application/x-www-form-urlencoded")
	}
	for k, v := range headers {
		r.Header.Set(k, v)
	}
	res, err := http.DefaultClient.Do(r)
	must(a.w.t, err)
	defer res.Body.Close()
	b, err := io.ReadAll(res.Body)
	must(a.w.t, err)
	return res.StatusCode, string(b)
}

func (a admin) press(p phone, button, why string) (int, string) {
	return a.do("POST", "/person/"+p.id, url.Values{"do": {button}, "why": {why}}, nil)
}

func has(t *testing.T, what, page, text string) {
	t.Helper()
	if !strings.Contains(page, text) {
		t.Errorf("%s: no %q in\n%s", what, text, page)
	}
}

func (w *world) why(p phone) string {
	w.t.Helper()
	all, err := w.s.suspects(context.Background())
	must(w.t, err)
	var out []string
	for _, r := range all {
		if r.UserID == p.id {
			out = append(out, fmt.Sprint(r.Kind, r.N))
		}
	}
	return strings.Join(out, " ")
}

func (w *world) sql(q string, args ...any) {
	w.t.Helper()
	_, err := w.owner.Exec(context.Background(), q, args...)
	must(w.t, err)
}

func TestClosingAnAccount(t *testing.T) {
	w := newWorld(t)
	a := w.admin()
	ana, ben := w.person("ana"), w.person("ben")
	w.sql(`update users set trial_micros = 500000 where id = $1`, ana.id)

	code, _ := a.press(ana, "ban", "")
	want(t, "needs a reason", code, 400)
	want(t, "still open", ana.ask(nil).status, 200)
	code, page := a.press(ana, "ban", "Resells <the> coach")
	want(t, "closed", code, 200)
	has(t, "reason", page, "Resells &lt;the&gt; coach")
	has(t, "who did it", page, "owner@example.com")

	got := ana.ask(nil)
	want(t, "coach", got.status, 403)
	want(t, "kind", got.kind(), "account_closed")
	has(t, "says who to write to", got.body, "help@nines.test")
	want(t, "backup", w.send("POST", "/v1/sync/push", ana.token, `{"changes":[]}`, nil).kind(), "account_closed")
	want(t, "someone else", ben.ask(nil).status, 200)
	want(t, "can take their data", w.send("GET", "/v1/account/export", ana.token, nil, nil).status, 200)
	want(t, "signing in again doesn't help", w.person("ana").ask(nil).kind(), "account_closed")

	want(t, "can delete", w.send("DELETE", "/v1/account", ana.token, nil, nil).status, 204)
	want(t, "nothing left that names them", w.one(`select count(*) from admin_log where user_id is not null or note <> ''`), 0)
	again := w.person("ana")
	want(t, "a new account", again.id != ana.id, true)
	want(t, "is closed too", again.ask(nil).kind(), "account_closed")

	a.press(again, "unban", "")
	want(t, "opened again", again.ask(nil).status, 200)
	a.press(again, "signout", "")
	want(t, "signed out", again.ask(nil).status, 401)
}

func TestDeletingAnOpenedAccountDoesntCloseTheNextOne(t *testing.T) {
	w := newWorld(t)
	a := w.admin()
	ana := w.person("ana")
	a.press(ana, "ban", "x")
	w.send("DELETE", "/v1/account", ana.token, nil, nil)
	again := w.person("ana")
	a.press(again, "unban", "")
	w.send("DELETE", "/v1/account", again.token, nil, nil)
	want(t, "coach", w.person("ana").ask(nil).status, 200)
}

func TestOddThingsAreNoticed(t *testing.T) {
	w := newWorld(t)
	ana, ben, cat := w.person("ana"), w.person("ben"), w.person("cat")
	want(t, "nothing yet", w.why(ana), "")

	want(t, "an old app", ana.ask(map[string]any{"model": "claude-opus-4-1"}).status, 400)
	want(t, "isn't tampering", w.one(`select count(*) from signals`), 0)
	for range 5 {
		want(t, "tampered", ana.ask(map[string]any{"service_tier": "priority"}).kind(), "not_allowed")
	}
	want(t, "ana", w.why(ana), "tampered5")

	w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
		event(rw, "message_start", `{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":10,"output_tokens":1}}}`)
		event(rw, "message_delta", `{"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{"output_tokens":1}}`)
		event(rw, "message_stop", `{"type":"message_stop"}`)
	})
	for range 5 {
		ben.ask(nil)
	}
	waitFor(t, func() bool { return w.why(ben) == "refused5" })

	// Two refunds, each told twice, and then someone else trying ben's plan.
	now := time.Now()
	for _, id := range []string{"1", "2"} {
		buy := map[string]string{"signed_transaction": w.receipt(id, cat.id, now.Add(time.Hour), now, nil)}
		want(t, "bought", w.send("POST", "/v1/billing/apple", cat.token, buy, nil).status, 200)
		for range 2 {
			want(t, "refund", w.storeNews("REFUND", w.receipt(id, cat.id, now.Add(time.Hour), now.Add(time.Second), jwt.MapClaims{"revocationDate": now.UnixMilli()}), nil), 200)
		}
		if id == "1" {
			want(t, "one refund is fine", w.why(cat), "")
		}
	}
	want(t, "cat", w.why(cat), "refund2")
	for range 3 {
		want(t, "not theirs", w.send("POST", "/v1/billing/apple", ben.token, map[string]string{"signed_transaction": w.receipt("1", "", now.Add(time.Hour), now, nil)}, nil).status, 409)
	}
	want(t, "ben", w.why(ben), "others_receipt3 refused5")

	// Looking at it settles it, until something new happens.
	w.admin().press(ana, "fine", "")
	want(t, "ana was fine", w.why(ana), "")
	w.sql(`update users set reviewed_at = now() - interval '2 days'`)
	want(t, "and then wasn't", w.why(ana), "tampered5")
}

func TestManyAccountsOrPhonesAreNoticed(t *testing.T) {
	w := newWorld(t)
	var p phone
	for i := range 3 {
		p = w.person(fmt.Sprint("p", i))
	}
	want(t, "a family", w.why(p), "")
	p = w.person("p3")
	want(t, "a farm", w.why(p), "network4")
	w.sql(`update users set network = null`)
	for range 5 {
		w.person("p3")
	}
	want(t, "six phones", w.why(p), "phones6")
	w.sql(`update users set reviewed_at = now()`)
	want(t, "looked at", w.why(p), "")

	w.sql(`update users set reviewed_at = null; delete from sessions`)
	w.sql(`insert into usage_days (user_id, day, cost_micros) values ($1, $2, 6000000)`, p.id, w.s.today())
	want(t, "a busy day", w.why(p), "")
	w.sql(`insert into signals (user_id, kind, day, n) values ($1, 'tampered', $2, 5)`, p.id, w.s.today())
	want(t, "open", w.why(p), "tampered5")
	w.sql(`update users set banned_at = now()`)
	want(t, "already closed", w.why(p), "")
}

func TestNetworks(t *testing.T) {
	s := &Server{cfg: Config{MasterKeys: []MasterKey{{1, randomBytes(32)}}}}
	same := func(a, b string) bool { return string(s.network(a)) == string(s.network(b)) }
	want(t, "one IPv6 connection", same("2001:db8:1:2::1", "2001:db8:1:2:ffff::9"), true)
	want(t, "two of them", same("2001:db8:1:2::1", "2001:db8:1:3::1"), false)
	want(t, "neighbours", same("203.0.113.4", "203.0.113.5"), false)
	want(t, "written the long way", same("203.0.113.4", "::ffff:203.0.113.4"), true)
	want(t, "nonsense", s.network("unknown") == nil, true)
}

func TestChoresAskOnceForEachPerson(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.sql(`insert into signals (user_id, kind, day, n) values ($1, 'tampered', $2, 9)`, p.id, w.s.today())
	for range 2 {
		must(t, w.s.Chores(context.Background()))
	}
	want(t, "asked", strings.Count(w.logs.String(), "Someone may be abusing"), 1)
	w.sql(`update users set reviewed_at = now() - interval '2 days', flagged_at = now() - interval '3 days'`)
	must(t, w.s.Chores(context.Background()))
	want(t, "asked again after it was fine once", strings.Count(w.logs.String(), "Someone may be abusing"), 2)
}

func TestAllTrialsTogetherHaveALimit(t *testing.T) {
	w := newWorld(t, func(c *Config) { c.Claude.TrialDayMicros = 1_000_000 })
	ana, ben, cat := w.person("ana"), w.person("ben"), w.person("cat")
	w.send("POST", "/v1/billing/apple", cat.token, map[string]string{"signed_transaction": w.receipt("1", cat.id, time.Now().Add(time.Hour), time.Now(), nil)}, nil)
	w.setClaude(reply(tokens{Input: 250_000})) // $1
	want(t, "paid doesn't count", cat.ask(nil).status, 200)
	want(t, "first", ana.ask(nil).status, 200)
	want(t, "deleting doesn't lower it", w.send("DELETE", "/v1/account", ana.token, nil, nil).status, 204)
	want(t, "then nobody", ben.ask(nil).kind(), "trials_full")
	want(t, "but who pays", cat.ask(nil).status, 200)
	has(t, "says so", w.logs.String(), "TRIAL_DAILY_USD")
	w.s.now = func() time.Time { return time.Now().Add(24 * time.Hour) }
	want(t, "tomorrow", ben.ask(nil).status, 200)
}

func TestAdminPage(t *testing.T) {
	w := newWorld(t)
	a := w.admin()
	code, page := a.do("GET", "/", nil, nil)
	want(t, "empty", code, 200)
	has(t, "empty", page, "Nobody right now.")

	p := w.person("ana")
	w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": w.receipt("2000001", p.id, time.Now().Add(time.Hour), time.Now(), nil)}, nil)
	want(t, "asked", p.ask(nil).status, 200)
	w.sql(`insert into signals (user_id, kind, day, n) values ($1, 'refund', $2, 3)`, p.id, w.s.today())
	_, page = a.do("GET", "/", nil, nil)
	has(t, "home", page, "Got refunds from Apple: 3")
	has(t, "home", page, "ana@privaterelay.appleid.com")
	for _, q := range []string{" ANA@privaterelay.appleid.com ", p.id, "2000001", w.s.anthropicID(p.id)} {
		code, page = a.do("GET", "/find?q="+url.QueryEscape(q), nil, nil)
		want(t, q, code, 200)
		has(t, q, page, "Account: <code>"+p.id)
	}
	if strings.Contains(page, "secret knee") {
		t.Error("what they said shows up")
	}
	code, _ = a.do("GET", "/find?q=nobody@example.com", nil, nil)
	want(t, "nobody", code, 404)
	code, _ = a.do("GET", "/person/1", nil, nil)
	want(t, "not an ID", code, 404)

	code, _ = a.do("POST", "/person/"+p.id, url.Values{"do": {"ban"}, "why": {"x"}}, map[string]string{"Sec-Fetch-Site": "cross-site", "Origin": "https://evil.example"})
	want(t, "from another site", code, 403)
	want(t, "still open", p.ask(nil).status, 200)
}

func TestAFreePlan(t *testing.T) {
	w := newWorld(t)
	a, p := w.admin(), w.person("ana")
	_, page := a.do("GET", "/", nil, nil)
	has(t, "newest", page, "/person/"+p.id)
	press := func(do string) { t.Helper(); a.do("POST", "/person/"+p.id, url.Values{"do": {do}}, nil) }

	w.sql(`update users set trial_micros = 2000000 where id = $1`, p.id)
	want(t, "trial used up", p.ask(nil).status, 402)
	press("free")
	want(t, "source", p.account().Plan.Source, "free")
	want(t, "works", p.ask(nil).status, 200)
	w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": w.receipt("2000001", p.id, time.Now().Add(time.Hour), time.Now(), map[string]any{"environment": "Sandbox"})}, nil)
	want(t, "a test purchase doesn't take it away", p.account().Plan.Source, "free")
	_, page = a.do("GET", "/person/"+p.id, nil, nil)
	has(t, "log", page, "made free for a year")

	w.sql(`delete from subscriptions where user_id = $1`, p.id)
	w.s.now = func() time.Time { return time.Now().Add(367 * 24 * time.Hour) }
	want(t, "ends", p.account().Plan.Source, "trial")
	w.s.now = time.Now
	press("unfree")
	want(t, "stopped", p.ask(nil).status, 402)
}

func TestALimitOfTheirOwn(t *testing.T) {
	w := newWorld(t)
	a, p, other := w.admin(), w.person("ana"), w.person("ben")
	set := func(usd string, status int) {
		t.Helper()
		code, _ := a.do("POST", "/person/"+p.id, url.Values{"do": {"limit"}, "why": {usd}}, nil)
		want(t, "limit "+usd, code, status)
	}
	for _, x := range []phone{p, other} {
		w.sql(`update users set free_until = now() + interval '1 year' where id = $1`, x.id)
		w.sql(`insert into usage_months (user_id, month, cost_micros) values ($1, date_trunc('month', now() at time zone 'UTC')::date, 12000000)`, x.id)
	}
	want(t, "used up", p.ask(nil).kind(), "budget_reached")
	set("24", 200)
	want(t, "half used", p.account().Usage.Used, 0.5)
	want(t, "works again", p.ask(nil).status, 200)
	want(t, "only for them", other.ask(nil).kind(), "budget_reached")
	_, page := a.do("GET", "/person/"+p.id, nil, nil)
	has(t, "page", page, "$24.00 a month")
	for _, bad := range []string{"0", "-5", "lots", "1001", "2.5"} {
		set(bad, 400)
	}
	set("", 200)
	want(t, "the usual again", p.ask(nil).kind(), "budget_reached")

	// It's about plans: a trial stays a trial.
	set("24", 200)
	w.sql(`update users set free_until = null, trial_micros = 2000000 where id = $1`, p.id)
	want(t, "trial", p.ask(nil).status, 402)
}

func TestAdminPageNeedsALogin(t *testing.T) {
	w := newWorld(t, func(c *Config) { c.Env = "production" })
	a := w.admin()
	for _, path := range []string{"/", "/find?q=x", "/person/x"} {
		code, _ := a.do("GET", path, nil, map[string]string{"X-Goog-Authenticated-User-Email": ""})
		want(t, path, code, 403)
	}
	code, _ := a.do("GET", "/", nil, nil)
	want(t, "signed in", code, 200)
	want(t, "not on the public address", w.send("GET", "/person/x", "", nil, nil).status, 404)
}

func waitFor(t *testing.T, ok func() bool) {
	t.Helper()
	for range 100 {
		if ok() {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Error("didn't happen in time")
}

func TestOneTrialPerPhone(t *testing.T) {
	w := newWorld(t, func(c *Config) { c.Apple.OneTrialPerPhone = true })
	signIn := func(name, phoneToken string) (answer, phone) {
		nonce := hex.EncodeToString(randomBytes(16))
		a := w.send("POST", "/v1/auth/apple", "", signInRequest{w.identityToken(name, nonce, nil), "code", nonce, "iPhone", phoneToken}, nil)
		var in signInResponse
		json.Unmarshal([]byte(a.body), &in)
		p := phone{w, in.Token, in.Account.ID}
		w.send("POST", "/v1/account/consent", p.token, nil, nil)
		return a, p
	}
	_, ana := signIn("ana", "phone-1")
	want(t, "first on this phone", ana.ask(nil).status, 200)
	_, again := signIn("ana2", "phone-1")
	want(t, "another Apple Account on it", again.ask(nil).kind(), "plan_needed")
	w.send("POST", "/v1/billing/apple", again.token, map[string]string{"signed_transaction": w.receipt("1", again.id, time.Now().Add(time.Hour), time.Now(), nil)}, nil)
	want(t, "who can still pay", again.ask(nil).status, 200)
	_, ben := signIn("ben", "phone-2")
	want(t, "another phone", ben.ask(nil).status, 200)

	a, _ := signIn("cat", "")
	want(t, "no word from Apple", a.kind(), "phone_unchecked")
	a, _ = signIn("cat", "fake-1")
	want(t, "made up", a.status, 400)
	want(t, "no account for that", w.one(`select count(*) from users`), 3)
	a, _ = signIn("ana", "")
	want(t, "someone we know", a.status, 200)

	// Leaving without using the trial keeps it for next time, on the same phone.
	_, dee := signIn("dee", "phone-3")
	w.send("DELETE", "/v1/account", dee.token, nil, nil)
	_, dee = signIn("dee", "phone-3")
	want(t, "back again", dee.ask(nil).status, 200)

	w.s.cfg.Apple.PhoneURL = "http://127.0.0.1:1"
	_, eve := signIn("eve", "phone-1")
	want(t, "Apple's trouble isn't theirs", eve.ask(nil).status, 200)
}
