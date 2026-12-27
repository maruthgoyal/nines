package nines

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"
)

func want[T comparable](t *testing.T, what string, got, want T) {
	t.Helper()
	if got != want {
		t.Errorf("%s: got %v, want %v", what, got, want)
	}
}

// MARK: Accounts

func TestSignInTwiceIsTheSameAccount(t *testing.T) {
	w := newWorld(t)
	a, b := w.person("ana"), w.person("ana")
	want(t, "account", a.id, b.id)
	want(t, "accounts", w.one(`select count(*) from users`), 1)
	want(t, "email", a.account().Email, "ana@privaterelay.appleid.com")
	want(t, "sign out", w.send("POST", "/v1/auth/signout", a.token, nil, nil).status, 204)
	want(t, "signed out", w.send("GET", "/v1/account", a.token, nil, nil).status, 401)
	want(t, "other phone stays in", w.send("GET", "/v1/account", b.token, nil, nil).status, 200)
}

func TestFirstSignInOnTwoPhonesAtOnce(t *testing.T) {
	w := newWorld(t)
	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() { w.person("ana") })
	}
	wg.Wait()
	want(t, "accounts", w.one(`select count(*) from users`), 1)
	want(t, "sessions", w.one(`select count(*) from sessions`), 8)
}

func TestForgedSignInsAreRefused(t *testing.T) {
	w := newWorld(t)
	try := func(token, nonce string) int {
		return w.send("POST", "/v1/auth/apple", "", signInRequest{IdentityToken: token, Nonce: nonce}, nil).status
	}
	n := "a-nonce-that-is-long-enough"
	for name, change := range map[string]func(jwt.MapClaims){
		"another app":   func(c jwt.MapClaims) { c["aud"] = "com.evil.app" },
		"not Apple":     func(c jwt.MapClaims) { c["iss"] = "https://evil.example" },
		"too old":       func(c jwt.MapClaims) { c["exp"] = time.Now().Add(-time.Hour).Unix() },
		"never expires": func(c jwt.MapClaims) { delete(c, "exp") },
		"wrong nonce":   func(c jwt.MapClaims) { c["nonce"] = "nope" },
		"no nonce":      func(c jwt.MapClaims) { delete(c, "nonce") },
		"nobody":        func(c jwt.MapClaims) { c["sub"] = "" },
	} {
		want(t, name, try(w.identityToken("eve", n, change), n), 401)
	}
	hs := jwt.NewWithClaims(jwt.SigningMethodHS256, jwt.MapClaims{"iss": "https://appleid.apple.com", "aud": "com.maruthgoyal.nines", "sub": "eve"})
	hs.Header["kid"] = "A"
	forged, _ := hs.SignedString([]byte("x"))
	want(t, "own signature", try(forged, n), 401)
	good := w.identityToken("ana", n, nil)
	want(t, "good", try(good, n), 200)
	want(t, "used again", try(good, n), 401)
	want(t, "accounts", w.one(`select count(*) from users`), 1)
}

func TestAppleBeingDownIsntTheirFault(t *testing.T) {
	w := newWorld(t)
	w.appleDown = true
	a := w.send("POST", "/v1/auth/apple", "", signInRequest{IdentityToken: w.identityToken("ana", "a-nonce-that-is-long-enough", nil), Nonce: "a-nonce-that-is-long-enough"}, nil)
	want(t, "status", a.status, 503)
	want(t, "kind", a.kind(), "apple_unavailable")
}

func TestSessionsLastAsLongAsTheyreUsed(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.s.db.Exec(context.Background(), `update sessions set last_used_at = now() - interval '2 hours', expires_at = now() + interval '1 minute'`)
	p.account()
	want(t, "longer", w.one(`select count(*) from sessions where expires_at > now() + interval '89 days'`), 1)
	w.s.db.Exec(context.Background(), `update sessions set expires_at = now() - interval '1 second'`)
	want(t, "expired", w.send("GET", "/v1/account", p.token, nil, nil).status, 401)
}

func TestDeletingRemovesEverythingAndTellsApple(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	receipt := w.receipt("1", p.id, time.Now().Add(time.Hour), time.Now(), nil)
	w.storeNews("SUBSCRIBED", receipt, nil)
	want(t, "paying", p.account().Plan.Source, "apple")
	p.ask(nil)
	w.send("POST", "/v1/sync/push", p.token, `{"changes":[{"kind":"food","key":"1","payload":{"a":1}}]}`, nil)

	w.mu.Lock()
	w.appleDown = true
	w.mu.Unlock()
	want(t, "deleted", w.send("DELETE", "/v1/account", p.token, nil, nil).status, 204)
	for _, table := range []string{"users", "sessions", "records", "subscriptions", "usage_months", "usage_holds"} {
		want(t, table, w.one(`select count(*) from `+table), 0)
	}
	want(t, "signed out", w.send("GET", "/v1/account", p.token, nil, nil).status, 401)
	want(t, "tried, and kept for later", w.one(`select count(*) from jobs where attempts = 1 and run_at > now()`), 1)
	w.mu.Lock()
	w.appleDown = false
	w.mu.Unlock()
	w.s.db.Exec(context.Background(), `update jobs set run_at = now()`)
	must(t, w.s.Chores(context.Background()))
	want(t, "done", w.one(`select count(*) from jobs`), 0)
	want(t, "Apple told", w.revoked[len(w.revoked)-1], "refresh-code-ana")
	// Late news about someone who left is fine.
	want(t, "late news", w.storeNews("EXPIRED", receipt, nil), 200)
}

func TestDeletingDoesntRestartTheTrial(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	p.ask(nil)
	before := w.one(`select trial_micros from users`)
	w.send("DELETE", "/v1/account", p.token, nil, nil)
	w.person("ana")
	want(t, "trial used", w.one(`select trial_micros from users`), before)
}

func TestAppleSaysTheyLeft(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	say := func(kind string) int {
		return w.send("POST", "/webhooks/apple-account", "", map[string]string{"payload": w.identityToken("", "", func(c jwt.MapClaims) {
			c["events"] = fmt.Sprintf(`{"type":%q,"sub":"ana"}`, kind)
		})}, nil).status
	}
	want(t, "revoked", say("consent-revoked"), 200)
	want(t, "signed out", w.send("GET", "/v1/account", p.token, nil, nil).status, 401)
	want(t, "still there", w.one(`select count(*) from users`), 1)
	want(t, "deleted", say("account-delete"), 200)
	want(t, "gone", w.one(`select count(*) from users`), 0)
	want(t, "forged", w.send("POST", "/webhooks/apple-account", "", map[string]string{"payload": "x.y.z"}, nil).status, 401)
}

// MARK: The coach

func TestReplyIsPassedOnAndCounted(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	r := tokens{Input: 1000, Output: 500}
	r.Server.Searches = 2
	w.setClaude(reply(r))
	a := p.ask(nil)
	want(t, "status", a.status, 200)
	if !strings.Contains(a.body, "let's go") || !strings.HasSuffix(a.body, "\"message_stop\"}\n\n") {
		t.Errorf("reply changed: %s", a.body)
	}
	// 1000 in at $4, 500 out at $20, two searches at a cent.
	want(t, "cost", w.one(`select trial_micros from users`), 4000+10000+20000)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
	h, in := w.headers[0], w.claudeIn[0]
	want(t, "key", h.Get("x-api-key"), "sk-ant-secret")
	want(t, "session stays here", h.Get("authorization"), "")
	want(t, "betas", strings.Join(h.Values("anthropic-beta"), ","), "server-side-fallback-2026-07-01")
	want(t, "words", in["messages"].([]any)[0].(map[string]any)["content"].(string), "my secret knee <pain>")
	id := in["metadata"].(map[string]any)["user_id"].(string)
	if id == "" || strings.Contains(id, p.id) {
		t.Error("Anthropic should get an ID that isn't ours")
	}
	for _, secret := range []string{"secret knee", p.token, "sk-ant-secret", "privaterelay"} {
		if strings.Contains(w.logs.String(), secret) {
			t.Errorf("%q is in the logs", secret)
		}
	}
}

func TestOnlyWhatTheAppNeedsGetsThrough(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	for name, change := range map[string]map[string]any{
		"model":           {"model": "claude-fable-5-2"},
		"fast mode":       {"speed": "fast"},
		"long":            {"max_tokens": 128000},
		"unlimited":       {"max_tokens": 0},
		"not streamed":    {"stream": false},
		"MCP":             {"mcp_servers": []any{}},
		"own identity":    {"metadata": map[string]string{"user_id": "x"}},
		"fallbacks":       {"fallbacks": []any{map[string]string{"model": "claude-fable-5-2"}}},
		"code execution":  {"tools": []any{map[string]any{"type": "code_execution_20260521", "name": "code_execution"}}},
		"endless search":  {"tools": []any{map[string]any{"type": "web_search_20260318", "name": "web_search"}}},
		"too many search": {"tools": []any{map[string]any{"type": "web_search_20260318", "name": "web_search", "max_uses": 100}}},
	} {
		want(t, name, p.ask(change).status, 400)
	}
	want(t, "signed out", phone{w: w}.ask(nil).status, 401)
	want(t, "reached Claude", len(w.claudeIn), 0)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
}

// A pause between sets: Claude reads the conversation again and says nothing.
func TestKeepingAConversationLoaded(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
		rw.Header().Set("content-type", "application/json")
		io.WriteString(rw, `{"model":"claude-opus-5-6","content":[],"stop_reason":"max_tokens","usage":{"input_tokens":0,"cache_read_input_tokens":130000,"cache_creation_input_tokens":0,"output_tokens":0}}`)
	})
	a := p.ask(map[string]any{"max_tokens": 0, "stream": false})
	want(t, "status", a.status, 200)
	if !strings.Contains(string(a.body), `"cache_read":130000`) {
		t.Errorf("the app should hear that it was still loaded: %s", a.body)
	}
	want(t, "what it cost", w.one(`select cost_micros from usage_days`), 26_000)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
	want(t, "suspicious", w.one(`select count(*) from signals`), 0)
}

func TestNothingIsSentWithoutConsent(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.s.db.Exec(context.Background(), `update users set consent_version = 0`)
	want(t, "coach", p.ask(nil).kind(), "consent_required")
	want(t, "backup", w.send("POST", "/v1/sync/push", p.token, `{"changes":[]}`, nil).kind(), "consent_required")
	want(t, "reached Claude", len(w.claudeIn), 0)
}

// The promise on the privacy page: what's said passes through and leaves nothing behind, also when something goes wrong.
func TestNothingSaidIsKept(t *testing.T) {
	w := newWorld(t)
	p := w.person("sam")
	const said, answered = "marked-knee-7731", "marked-reply-4402"
	photo := base64.StdEncoding.EncodeToString([]byte(strings.Repeat("marked-photo-9058 ", 50)))
	system := map[string]any{"system": "marked-plan-2216"}
	marks := []string{said, answered, photo[:40], "marked-photo-9058", "marked-plan-2216", "marked-field-1180", "marked-"}
	for _, m := range marks[:5] {
		marks = append(marks, hex.EncodeToString([]byte(m)), base64.RawStdEncoding.EncodeToString([]byte(m))[:12])
	}
	everything := func() map[string]string {
		rows, err := w.owner.Query(context.Background(), `select table_name from information_schema.tables where table_schema = 'public'`)
		must(t, err)
		names, err := pgx.CollectRows(rows, pgx.RowTo[string])
		must(t, err)
		all := map[string]string{}
		for _, n := range names {
			var v string
			must(t, w.owner.QueryRow(context.Background(), `select coalesce(string_agg(x::text, E'\n' order by x::text), '') from `+pgx.Identifier{n}.Sanitize()+` x`).Scan(&v))
			all[n] = v
		}
		return all
	}
	before := everything()
	ask := func(change map[string]any) answer {
		b := map[string]any{"messages": []any{map[string]any{"role": "user", "content": []any{
			map[string]any{"type": "text", "text": said},
			map[string]any{"type": "image", "source": map[string]string{"type": "base64", "media_type": "image/jpeg", "data": photo}}}}}}
		maps.Copy(b, system)
		maps.Copy(b, change)
		return p.ask(b)
	}
	speaks := func(end string) http.HandlerFunc {
		return func(rw http.ResponseWriter, r *http.Request) {
			event(rw, "message_start", `{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":10,"output_tokens":1}}}`)
			event(rw, "content_block_delta", `{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"`+answered+`"}}`)
			if end == "" {
				rw.(http.Flusher).Flush()
				panic(http.ErrAbortHandler)
			}
			event(rw, "message_delta", `{"type":"message_delta","delta":{"stop_reason":"`+end+`"},"usage":{"output_tokens":5}}`)
			event(rw, "message_stop", `{"type":"message_stop"}`)
		}
	}
	for _, end := range []string{"end_turn", "refusal", ""} {
		w.setClaude(speaks(end))
		if a := ask(nil); a.status != 200 || !strings.Contains(a.body, answered) {
			t.Fatal(end, a.status, a.body)
		}
	}
	sent, _ := json.Marshal(w.claudeIn)
	if !strings.Contains(string(sent), said) || !strings.Contains(string(sent), photo) || !strings.Contains(string(sent), "marked-plan-2216") {
		t.Fatal("Claude has to get all of it, or this shows nothing")
	}
	for _, status := range []int{400, 401, 403, 404, 413, 429, 500, 529} {
		// Claude can quote what it was sent.
		w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
			rw.WriteHeader(status)
			fmt.Fprintf(rw, `{"type":"error","error":{"type":"some_error","message":"API usage limits? No: %s %s"}}`, said, photo)
		})
		ask(nil)
		w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
			rw.WriteHeader(status)
			fmt.Fprintf(rw, `{"type":"error","error":{"type":"some_error","message":"messages.0: %s %s"}}`, said, photo)
		})
		ask(nil)
	}
	w.setClaude(func(http.ResponseWriter, *http.Request) { panic(http.ErrAbortHandler) }) // the line goes dead
	ask(nil)
	w.setClaude(speaks("end_turn"))
	ask(map[string]any{"marked-field-1180": said})
	ask(map[string]any{"model": said})
	ask(map[string]any{"max_tokens": said})
	ask(map[string]any{"tools": []any{map[string]any{"type": said}}})
	ask(map[string]any{"tools": said})
	ask(map[string]any{"messages": strings.Repeat(said+" ", 60_000)})
	v := map[string]string{"anthropic-version": "2026-10-21"}
	w.send("POST", "/v1/messages", p.token, `{"messages":"`+said, v)
	w.send("POST", "/v1/messages", p.token, `{"messages":"`+said+`"}`+said, v)
	w.send("POST", "/v1/messages", p.token, `{"messages":[`+strings.Repeat("0,", 3_000_000)+`"`+said+`"]}`, v)
	w.send("POST", "/v1/messages", "", `{"messages":"`+said+`"}`, v)
	must(t, w.s.Chores(context.Background()))

	places := everything()
	for name, v := range places {
		// What a reply may leave: what it cost, and that something odd happened.
		if v != before[name] && !slices.Contains([]string{"usage_days", "usage_months", "usage_holds", "trial_days", "users", "signals", "jobs", "sessions"}, name) {
			t.Errorf("a reply changed %s: %s", name, v)
		}
	}
	places["the log"] = w.logs.String()
	rec := httptest.NewRecorder()
	w.s.Metrics().ServeHTTP(rec, httptest.NewRequest("GET", "/metrics", nil))
	places["the metrics"] = rec.Body.String()
	places["their data"] = w.send("GET", "/v1/account/export", p.token, nil, nil).body
	if strings.Count(places["the log"], `"/v1/messages"`) < 25 || places["usage_days"] == "" {
		t.Fatal("nothing was looked at")
	}
	for name, v := range places {
		for _, m := range marks {
			if strings.Contains(v, m) {
				t.Errorf("%q is in %s", m, name)
			}
		}
	}
}

func TestAPanicOnlySaysWhatKindItWas(t *testing.T) {
	w := newWorld(t)
	for _, v := range []any{"marked-knee", errors.New("marked-knee"), map[string]string{"a": "marked-knee"}} {
		rec := httptest.NewRecorder()
		w.s.wrap("GET /x", func(http.ResponseWriter, *http.Request) error { panic(v) }).ServeHTTP(rec, httptest.NewRequest("GET", "/x", nil))
		if rec.Code != 500 || strings.Contains(rec.Body.String()+w.logs.String(), "marked-knee") {
			t.Fatal(rec.Code, rec.Body.String())
		}
	}
	if !strings.Contains(w.logs.String(), "server_test.go") {
		t.Fatal("it should still say where")
	}
}

func TestTheServerSaysWhichWayChatsGo(t *testing.T) {
	w := newWorld(t)
	p := w.person("sam")
	if p.account().Direct {
		t.Fatal("through here, unless told otherwise")
	}
	w.s.cfg.Claude.Direct = true
	if !p.account().Direct {
		t.Fatal("COACH_DIRECT should reach the app")
	}
}

func TestTrialEndsAndAPlanBringsTheCoachBack(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.setClaude(reply(tokens{Input: 400_000, Output: 20_000})) // $2
	want(t, "first", p.ask(nil).status, 200)
	want(t, "used", p.account().Usage.Used, 1)
	a := p.ask(nil)
	want(t, "over", a.status, 402)
	want(t, "kind", a.kind(), "plan_needed")
	w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": w.receipt("1", p.id, time.Now().Add(time.Hour), time.Now(), nil)}, nil)
	want(t, "fresh month", p.account().Usage.Used, 0)
	for range 6 {
		want(t, "paid", p.ask(nil).status, 200)
	}
	want(t, "month's limit", p.ask(nil).kind(), "budget_reached")
	// A new month.
	w.s.now = func() time.Time { return time.Now().AddDate(0, 1, 1) }
	want(t, "next month", w.one(`select count(*) from usage_months`), 1)
	want(t, "back", p.account().Usage.Used, 0)
}

func TestManyAtOnceCantOverspend(t *testing.T) {
	w := newWorld(t, func(c *Config) { c.Claude.TrialMicros = 12_000_000 })
	p := w.person("ana")
	gate := make(chan struct{})
	open := sync.OnceFunc(func() { close(gate) })
	w.setClaude(func(rw http.ResponseWriter, r *http.Request) { <-gate; reply(tokens{Input: 100, Output: 10})(rw, r) })
	var wg sync.WaitGroup
	var mu sync.Mutex
	got := map[int]int{}
	for range 30 {
		wg.Go(func() {
			s := p.ask(nil).status
			mu.Lock()
			got[s]++
			n := got[429]
			mu.Unlock()
			if n == 30-mostAtOnce {
				open()
			}
		})
	}
	wg.Wait()
	want(t, "let in", got[200], mostAtOnce)
	want(t, "told to wait", got[429], 30-mostAtOnce)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
	want(t, "cost", w.one(`select trial_micros from users`), int64(mostAtOnce*(400+200)))
}

// A few huge requests at once used to get a trial's worth each.
func TestHugeRequestsWaitForEachOther(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	gate := make(chan struct{})
	w.setClaude(func(rw http.ResponseWriter, r *http.Request) { <-gate; reply(tokens{Input: 200_000})(rw, r) })
	huge := map[string]any{"messages": []any{map[string]any{"role": "user", "content": strings.Repeat("abc", 200_000)}}, "max_tokens": 32000}
	first := make(chan int, 1)
	go func() { first <- p.ask(huge).status }()
	waitFor(t, func() bool { return w.one(`select count(*) from usage_holds`) == 1 })
	want(t, "second", p.ask(huge).status, 429)
	want(t, "small one", p.ask(nil).status, 429)
	close(gate)
	want(t, "first", <-first, 200)
	want(t, "room is free again", w.s.room.left, int64(mostRoom))

	huge["messages"] = []any{map[string]any{"role": "user", "content": strings.Repeat("abc", mostInput+1)}}
	a := p.ask(huge)
	want(t, "far too long", a.status, 400)
	has(t, "so the app starts over", a.body, "too long")
}

func TestWhatARequestCouldCost(t *testing.T) {
	read := func(text string) [2]int64 {
		var v any
		must(t, json.Unmarshal([]byte(text), &v))
		w, d := inputTokens(v, false)
		return [2]int64{w, d}
	}
	photo := read(`[{"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"` + strings.Repeat("A", 3_000_000) + `"}}]`)
	if photo[0] > 6000 || photo[1] != 0 {
		t.Error("a photo isn't text", photo)
	}
	hidden := read(`[{"type":"tool_use","input":{"type":"base64","media_type":"image/x","content":[{"type":"image","source":{"type":"base64","media_type":"image/x","data":"` + strings.Repeat("A", 3_000_000) + `"}}]}}]`)
	if hidden[0] < 1_000_000 {
		t.Error("text dressed up as a photo is still text", hidden)
	}
	want(t, "a document", read(`{"type":"document","source":{"type":"base64","media_type":"application/pdf","data":"AAAA"}}`)[1], mostInput)
	want(t, "a document by address", read(`{"type":"document","source":{"type":"url","url":"https://x.test/a.pdf"}}`)[1], mostInput)
}

func TestRoom(t *testing.T) {
	r := newRoom()
	a, err := r.take("ana", mostRoomEach)
	must(t, err)
	if _, err := r.take("ana", 1); err == nil {
		t.Error("one person took more than their share")
	}
	for _, who := range []string{"ben", "cat", "eva", "fay", "gus"} {
		_, err = r.take(who, mostRoomEach)
		must(t, err)
	}
	if _, err := r.take("dan", 1); err == nil {
		t.Error("took room that isn't there")
	}
	a()
	a()
	want(t, "back once", r.left, int64(mostRoomEach))
}

// Saying that something big is coming used to be enough to keep everyone else out.
func TestSlowUploadsDontKeepOthersOut(t *testing.T) {
	w := newWorld(t)
	upload := func(p phone, path string) {
		c, err := net.Dial("tcp", strings.TrimPrefix(w.url, "http://"))
		must(t, err)
		t.Cleanup(func() { c.Close() })
		fmt.Fprintf(c, "POST %s HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer %s\r\nContent-Length: %d\r\n\r\n{", path, p.token, mostPush)
	}
	arrived := func() int64 { w.s.room.mu.Lock(); defer w.s.room.mu.Unlock(); return mostRoom - w.s.room.left }
	for i := range 8 {
		p := w.person(fmt.Sprint("slow", i))
		for range 4 {
			upload(p, "/v1/messages")
			upload(p, "/v1/sync/push")
		}
	}
	waitFor(t, func() bool { return arrived() == 64 })
	ana := w.person("ana")
	want(t, "someone else's coach", ana.ask(nil).status, 200)
	want(t, "and backup", w.send("GET", "/v1/sync/pull?since=0", ana.token, nil, nil).status, 200)

	greedy := w.person("greedy")
	for range 20 {
		upload(greedy, "/v1/messages")
	}
	open := func() int { w.s.openBy.mu.Lock(); defer w.s.openBy.mu.Unlock(); return w.s.openBy.open[greedy.id] }
	waitFor(t, func() bool { return open() == w.s.openBy.most })
	want(t, "one person can't take every place", greedy.ask(nil).status, 429)
	want(t, "which is only about them", ana.ask(nil).status, 200)
}

// deadlined remembers how long a reply was given.
type deadlined struct {
	*httptest.ResponseRecorder
	until time.Time
}

func (d *deadlined) SetWriteDeadline(t time.Time) error { d.until = t; return nil }

func TestSlowReadersAreCutOff(t *testing.T) {
	for size, most := range map[int]time.Duration{10: 31 * time.Second, mostBackup: 8 * time.Minute} {
		d := &deadlined{ResponseRecorder: httptest.NewRecorder()}
		(&statusWriter{ResponseWriter: d}).Write(make([]byte, size))
		if left := time.Until(d.until); left < 29*time.Second || left > most {
			t.Errorf("%d bytes may take %v", size, left)
		}
	}
}

func TestStrangersAreLimitedByAddress(t *testing.T) {
	w := newWorld(t, func(c *Config) { c.IPHeader = "x-test-ip" })
	for _, l := range []*limiter{w.s.byIP, w.s.anyone} {
		l.most, l.rate = 3, 0.001
	}
	try := func(method, path, token, ip string) int {
		return w.send(method, path, token, nil, map[string]string{"x-test-ip": ip}).status
	}
	ana := w.person("ana")
	for i := range 3 {
		want(t, "made up", try("GET", "/v1/account", strings.Repeat("x", 50), fmt.Sprintf("2001:db8:1:2::%d", i)), 401)
	}
	want(t, "the same connection, another of its addresses", try("GET", "/v1/account", strings.Repeat("y", 50), "2001:db8:1:2::9"), 429)
	want(t, "another connection", try("GET", "/v1/account", strings.Repeat("x", 50), "2001:db8:1:3::1"), 401)
	for range 5 {
		want(t, "a real one doesn't count", try("GET", "/v1/account", ana.token, "192.0.2.1"), 200)
	}
	for range 3 {
		want(t, "news from no one", try("POST", "/webhooks/appstore", "", "192.0.2.2"), 400)
	}
	want(t, "enough of that", try("POST", "/webhooks/apple-account", "", "192.0.2.2"), 429)
	want(t, "the outside check always gets through", try("GET", "/health", "", "192.0.2.2"), 204)
}

func TestStorageHasALimit(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.sql(`insert into records (user_id, kind, key, body, rev) select $1, 'food', 'old' || i, convert_to(repeat('x', 1 << 20), 'UTF8'), 0 from generate_series(1, 50) i`, p.id)
	want(t, "full", w.send("POST", "/v1/sync/push", p.token, `{"changes":[{"kind":"food","key":"1","payload":{}}]}`, nil).status, 413)
	want(t, "nothing added", w.one(`select count(*) from records`), 50)
	w.sql(`delete from records`)
	want(t, "room again", w.send("POST", "/v1/sync/push", p.token, `{"changes":[{"kind":"food","key":"1","payload":{}}]}`, nil).status, 200)

	crash := map[string]any{"app_version": "1.0", "os_version": "26", "report": map[string]int{"a": 1}}
	want(t, "a crash", w.send("POST", "/v1/crashes", "", crash, nil).status, 204)
	w.sql(`alter table crash_reports alter column report set storage external`)
	w.sql(`insert into crash_reports (app_version, os_version, report) values ('1.0', '26', to_jsonb(repeat('x', 21 << 20)))`)
	want(t, "still fine to the phone", w.send("POST", "/v1/crashes", "", crash, nil).status, 204)
	want(t, "but not kept", w.one(`select count(*) from crash_reports`), 2)

	w.s.cfg.DatabaseAlert = 1
	must(t, w.s.Chores(context.Background()))
	has(t, "says so", w.logs.String(), "filling up")
}

func TestHangingUpStillCounts(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	for name, began := range map[string]bool{"before the first word": false, "while Claude thinks": true} {
		w.sql(`update users set trial_micros = 0`)
		asked, left := make(chan bool), make(chan bool)
		w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
			if began {
				event(rw, "ping", `{"type":"ping"}`)
				rw.(http.Flusher).Flush()
			}
			close(asked)
			<-left
			reply(tokens{Input: 1000, Output: 500})(rw, r)
		})
		ctx, hangUp := context.WithCancel(context.Background())
		req, _ := http.NewRequestWithContext(ctx, "POST", w.url+"/v1/messages", strings.NewReader(`{"model":"claude-opus-5-6","max_tokens":100,"stream":true,"messages":[]}`))
		req.Header.Set("authorization", "Bearer "+p.token)
		req.Header.Set("anthropic-version", "2026-10-21")
		go http.DefaultClient.Do(req)
		<-asked
		hangUp()
		time.Sleep(50 * time.Millisecond)
		close(left)
		waitFor(t, func() bool { return w.one(`select count(*) from usage_holds`) == 0 })
		want(t, name, w.one(`select trial_micros from users`), 4000+10000)
	}
}

func TestHiddenThinkingCountsWhenAReplyBreaksOff(t *testing.T) {
	m := meter{model: "claude-opus-5-6", started: true, since: time.Now().Add(-time.Minute)}
	if n := m.total().Output; n < 6000 || n > 6100 {
		t.Error("a minute of thinking", n)
	}
}

func TestDeletingDoesntRestartTheMonth(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	buy := func(p phone) {
		want(t, "bought", w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": w.receipt("1", p.id, time.Now().Add(time.Hour), time.Now(), nil)}, nil).status, 200)
	}
	buy(p)
	w.setClaude(reply(tokens{Output: 600_000}))
	want(t, "all of it", p.ask(nil).status, 200)
	for range 2 {
		w.send("DELETE", "/v1/account", p.token, nil, nil)
		p = w.person("ana")
		buy(p)
		want(t, "still used up", p.ask(nil).kind(), "budget_reached")
	}
}

func TestDeletingDuringAReplyStillCounts(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	started, finish := make(chan bool), make(chan bool)
	w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
		close(started)
		<-finish
		reply(tokens{Input: 1000, Output: 500})(rw, r)
	})
	done := make(chan answer)
	go func() { done <- p.ask(nil) }()
	<-started
	held := w.one(`select micros from usage_holds`)
	want(t, "deleted", w.send("DELETE", "/v1/account", p.token, nil, nil).status, 204)
	close(finish)
	<-done
	w.person("ana")
	want(t, "trial", w.one(`select trial_micros from users`), held)
	want(t, "all trials", w.one(`select micros from trial_days`), held)
}

func TestTinyValuesCantFillTheMemory(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	many := strings.TrimSuffix(strings.Repeat("{},", mostValues+1), ",")
	want(t, "message", w.send("POST", "/v1/messages", p.token, `{"messages":[`+many+`]}`, nil).status, 400)
	want(t, "backup", w.send("POST", "/v1/sync/push", p.token, `{"changes":[`+many+`]}`, nil).status, 413)
	want(t, "commas in text are fine", tooManyValues([]byte(`"\"`+strings.Repeat(",", mostValues+1)+`"`)), false)
}

func TestTextTheDatabaseCantHoldIsTheirMistake(t *testing.T) {
	w := newWorld(t)
	want(t, "status", w.send("POST", "/v1/crashes", "", `{"app_version":"1\u0000","os_version":"x","report":{}}`, nil).status, 400)
}

func TestOurProblemsWithClaudeStayOurs(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	for _, c := range []struct {
		status int
		body   string
		want   int
		kind   string
	}{
		{401, `{"error":{"type":"authentication_error","message":"invalid x-api-key"}}`, 503, "coach_unavailable"},
		{400, `{"error":{"type":"invalid_request_error","message":"Your credit balance is too low"}}`, 503, "coach_unavailable"},
		{400, `{"error":{"type":"invalid_request_error","message":"You have reached your specified API usage limits. You will regain access on 2027-01-01 at 00:00 UTC."}}`, 403, "coach_resting"},
		{429, `{"error":{"type":"rate_limit_error","message":"You have reached your API usage limits: your organization has crossed its monthly API usage threshold.","details":{"error_code":"enforced_spend_limit_reached"}}}`, 403, "coach_resting"},
		{429, `{"error":{"type":"rate_limit_error","message":"slow down"}}`, 529, "overloaded_error"},
		{529, `{"error":{"type":"overloaded_error","message":"busy"}}`, 529, "overloaded_error"},
		{400, `{"error":{"type":"invalid_request_error","message":"thinking blocks changed"}}`, 400, "invalid_request_error"},
	} {
		w.setClaude(func(rw http.ResponseWriter, r *http.Request) { rw.WriteHeader(c.status); io.WriteString(rw, c.body) })
		a := p.ask(nil)
		want(t, c.body, a.status, c.want)
		want(t, c.body, a.kind(), c.kind)
		if strings.Contains(a.body, "credit balance") || strings.Contains(a.body, "x-api-key") || strings.Contains(a.body, "API usage") {
			t.Errorf("told the phone too much: %s", a.body)
		}
	}
	want(t, "free", w.one(`select trial_micros from users`), 0)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
	want(t, "says when our limit is reached", strings.Count(w.logs.String(), "spend limit is reached"), 2)
}

func TestCostCountsEveryAttempt(t *testing.T) {
	var m meter
	m.read([]byte(`data: {"type":"message_start","message":{"model":"claude-opus-4-8","usage":{"input_tokens":10,"cache_read_input_tokens":1000000,"output_tokens":1}}}`))
	m.read([]byte(`data: {"type":"message_delta","usage":{"output_tokens":100,"iterations":[{"type":"message","model":"claude-opus-5-6","input_tokens":1000000,"output_tokens":0},{"type":"fallback_message","model":"claude-opus-4-8","input_tokens":10,"cache_read_input_tokens":1000000,"output_tokens":100}]}}`))
	m.read([]byte(`data: {"type":"message_stop"}`))
	want(t, "micros", m.total().micros(m.model), 4_000_000+50+500_000+2500)
}

// MARK: The App Store

func TestAppStorePlan(t *testing.T) {
	w := newWorld(t)
	p, other := w.person("ana"), w.person("bo")
	now := time.Now().Truncate(time.Millisecond)
	post := func(p phone, r string) answer {
		return w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": r}, nil)
	}
	first := w.receipt("1", p.id, now.Add(24*time.Hour), now, nil)
	want(t, "bought", post(p, first).status, 200)
	want(t, "source", p.account().Plan.Source, "apple")
	want(t, "someone else's", post(other, first).kind(), "other_account")

	want(t, "turned off", w.storeNews("DID_CHANGE_RENEWAL_STATUS", w.receipt("1", p.id, now.Add(24*time.Hour), now.Add(time.Second), nil), jwt.MapClaims{"autoRenewStatus": 0, "signedDate": now.Add(time.Second).UnixMilli()}), 200)
	want(t, "ends", p.account().Plan.Renews, false)
	// The phone sends the same receipt at every start. It doesn't know about renewals.
	post(p, w.receipt("1", p.id, now.Add(24*time.Hour), now.Add(2*time.Second), nil))
	want(t, "still ends", p.account().Plan.Renews, false)

	want(t, "renewed", w.storeNews("DID_RENEW", w.receipt("1", p.id, now.Add(48*time.Hour), now.Add(3*time.Second), nil), jwt.MapClaims{"autoRenewStatus": 1, "signedDate": now.Add(3 * time.Second).UnixMilli()}), 200)
	want(t, "until", p.account().Plan.ValidUntil.Equal(now.Add(48*time.Hour)), true)

	want(t, "refunded", w.storeNews("REFUND", w.receipt("1", p.id, now.Add(48*time.Hour), now.Add(4*time.Second), jwt.MapClaims{"revocationDate": now.Add(-time.Minute).UnixMilli()}), nil), 200)
	want(t, "over", p.account().Plan.Source, "trial")
	post(p, first)
	want(t, "an old receipt doesn't undo that", p.account().Plan.Source, "trial")
}

func TestAppStoreGracePeriodKeepsTheCoach(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	now := time.Now()
	want(t, "failed card", w.storeNews("DID_FAIL_TO_RENEW", w.receipt("1", p.id, now.Add(-time.Hour), now, nil), jwt.MapClaims{"autoRenewStatus": 1, "signedDate": now.UnixMilli(), "gracePeriodExpiresDate": now.Add(72 * time.Hour).UnixMilli()}), 200)
	want(t, "source", p.account().Plan.Source, "apple")
	want(t, "over", w.storeNews("GRACE_PERIOD_EXPIRED", w.receipt("1", p.id, now.Add(-time.Hour), now.Add(time.Second), nil), jwt.MapClaims{"autoRenewStatus": 1, "signedDate": now.Add(time.Second).UnixMilli()}), 200)
	want(t, "source", p.account().Plan.Source, "trial")
}

func TestWritingToTheDatabaseDoesntOpenSomeonesBackup(t *testing.T) {
	w := newWorld(t)
	ana, eve := w.person("ana"), w.person("eve")
	want(t, "saved", w.send("POST", "/v1/sync/push", ana.token, `{"changes":[{"kind":"food","key":"1","payload":{"a":1}}]}`, nil).status, 200)

	w.sql(`update sessions set user_id = $1 where user_id = $2`, ana.id, eve.id)
	want(t, "her own sign-in, pointed at someone else", w.send("GET", "/v1/account", eve.token, nil, nil).status, 401)

	w.sql(`update users set apple_sub = 'ana2' where id = $1`, ana.id)
	w.sql(`update users set apple_sub = 'ana' where id = $1`, eve.id)
	w.sql(`update users set apple_sub = 'eve' where id = $1`, ana.id)
	in := w.person("eve")
	want(t, "signed in as the other account", in.id, ana.id)
	for _, path := range []string{"/v1/sync/pull?since=0", "/v1/account/export"} {
		if a := w.send("GET", path, in.token, nil, nil); a.status != 500 || strings.Contains(a.body, `"a"`) {
			t.Errorf("%s: %d %s", path, a.status, a.body)
		}
	}
}

func TestForgedReceiptsAreRefused(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	post := func(r string) int {
		return w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": r}, nil).status
	}
	later := time.Now().Add(time.Hour)
	want(t, "another app", post(w.receipt("1", p.id, later, time.Now(), jwt.MapClaims{"bundleId": "com.evil"})), 400)
	want(t, "another product", post(w.receipt("1", p.id, later, time.Now(), jwt.MapClaims{"productId": "sticker"})), 400)
	good := w.store
	w.store = newStoreSigner(t, true)
	want(t, "another root", post(w.receipt("1", p.id, later, time.Now(), nil)), 400)
	w.store = newStoreSigner(t, false)
	w.s.roots = w.store.roots
	want(t, "Apple's root, but not the store", post(w.receipt("1", p.id, later, time.Now(), nil)), 400)
	w.store, w.s.roots = good, good.roots
	parts := strings.Split(w.receipt("1", p.id, later, time.Now(), nil), ".")
	want(t, "edited", post(parts[0]+"."+parts[1]+"x."+parts[2]), 400)
	want(t, "plans", w.one(`select count(*) from subscriptions`), 0)
}

func TestTestPurchasesGetATrialsWorth(t *testing.T) {
	w := newWorld(t)
	p := w.person("reviewer")
	w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": w.receipt("1", p.id, time.Now().Add(time.Hour), time.Now(), jwt.MapClaims{"environment": "Sandbox"})}, nil)
	want(t, "works", p.account().Plan.Source, "apple")
	w.setClaude(reply(tokens{Input: 500_000}))
	want(t, "coach", p.ask(nil).status, 200)
	want(t, "limit", p.ask(nil).kind(), "budget_reached")
}

func TestFriendsHaveTheWholePlanBeforeLaunch(t *testing.T) {
	w := newWorld(t)
	w.s.cfg.FriendsUntil = time.Now().Add(720 * time.Hour)
	test := jwt.MapClaims{"environment": "Sandbox"}
	buy := func(p phone, id string, expires time.Time, change jwt.MapClaims) {
		want(t, "bought", w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": w.receipt(id, p.id, expires, time.Now(), change)}, nil).status, 200)
	}
	ana, ben, cat := w.person("ana"), w.person("ben"), w.person("cat")
	buy(ana, "1", time.Now().Add(-time.Hour), test) // TestFlight's week is over
	got := ana.account().Plan
	want(t, "ana", got.Source, "apple")
	want(t, "renews", got.Renews, false)
	want(t, "until", got.ValidUntil.Unix(), w.s.cfg.FriendsUntil.Unix())
	w.setClaude(reply(tokens{Input: 500_000}))
	want(t, "coach", ana.ask(nil).status, 200)
	want(t, "still going", ana.ask(nil).status, 200)

	buy(ben, "2", time.Now().Add(-time.Hour), nil)
	want(t, "a plan that ended", ben.account().Plan.Source, "free")
	buy(cat, "3", time.Now().Add(time.Hour), jwt.MapClaims{"environment": "Sandbox", "revocationDate": time.Now().UnixMilli()})
	want(t, "a refunded one", cat.account().Plan.Source, "free")
	dan := w.person("dan")
	want(t, "without picking a plan", dan.account().Plan.Source, "free")
	want(t, "until", dan.account().Plan.ValidUntil.Unix(), w.s.cfg.FriendsUntil.Unix())
	want(t, "dan's coach", dan.ask(nil).status, 200)
	want(t, "past the trial's worth", dan.ask(nil).status, 200)

	w.s.cfg.FriendsUntil = time.Now().Add(-time.Second)
	want(t, "ana afterwards", ana.account().Plan.Source, "trial")
	want(t, "dan afterwards", dan.account().Plan.Source, "trial")
}

func TestAFreeCodeDoesntLookLikeItRenews(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	now := time.Now()
	r := w.receipt("1", "", now.Add(720*time.Hour), now, jwt.MapClaims{"offerType": 3})
	renewal := jwt.MapClaims{"autoRenewStatus": 0, "signedDate": now.UnixMilli()}
	want(t, "nobody's yet", w.storeNews("SUBSCRIBED", r, renewal), 200)
	w.mu.Lock()
	w.storeSays = map[string]any{"data": []any{map[string]any{"lastTransactions": []any{map[string]any{"originalTransactionId": "1",
		"signedTransactionInfo": r, "signedRenewalInfo": w.store.sign(t, renewal)}}}}}
	w.mu.Unlock()
	want(t, "redeemed", w.send("POST", "/v1/billing/apple", p.token, map[string]string{"signed_transaction": r}, nil).status, 200)
	want(t, "plan", p.account().Plan.Source, "apple")
	want(t, "renews", p.account().Plan.Renews, false)
}

func TestLostNewsIsFound(t *testing.T) {
	w := newWorld(t)
	a := w.person("ana")
	now := time.Now()
	w.storeNews("SUBSCRIBED", w.receipt("1", a.id, now.Add(-time.Minute), now.Add(-3*time.Hour), nil), jwt.MapClaims{"autoRenewStatus": 1, "signedDate": now.Add(-3 * time.Hour).UnixMilli()})
	w.mu.Lock()
	w.storeSays = map[string]any{"data": []any{map[string]any{"lastTransactions": []any{map[string]any{"originalTransactionId": "1",
		"signedTransactionInfo": w.receipt("1", a.id, now.Add(720*time.Hour), now, nil), "signedRenewalInfo": w.store.sign(t, jwt.MapClaims{"autoRenewStatus": 1, "signedDate": now.UnixMilli()})}}}}}
	w.mu.Unlock()
	want(t, "ana ran out", a.account().Plan.Source, "trial")
	w.s.recheckSubscriptions(context.Background())
	want(t, "ana", a.account().Plan.Source, "apple")
}

func TestAppleRootIsTheRealOne(t *testing.T) {
	want(t, "fingerprint", certFingerprint(t), "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179")
}

// MARK: Serverless

func TestDeletingTellsAppleBeforeAnswering(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	want(t, "deleted", w.send("DELETE", "/v1/account", p.token, nil, nil).status, 204)
	want(t, "Apple told", len(w.revoked), 1)
	want(t, "nothing left to do", w.one(`select count(*) from jobs`), 0)
}

func TestTheDatabaseMayFallAsleep(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.one(`select count(*) from (select pg_terminate_backend(pid) from pg_stat_activity where datname = current_database() and pid <> pg_backend_pid()) x`)
	time.Sleep(1100 * time.Millisecond) // the pool checks connections that have been idle for a second
	want(t, "coach", p.ask(nil).status, 200)
}

func TestBeingStoppedCutsRepliesOffButCountsThem(t *testing.T) {
	w := newWorld(t, func(c *Config) { c.Serverless = true })
	p := w.person("ana")
	started := make(chan bool)
	w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
		event(rw, "message_start", `{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":1000,"output_tokens":1}}}`)
		rw.(http.Flusher).Flush()
		close(started)
		<-r.Context().Done()
	})
	l, err := net.Listen("tcp", "127.0.0.1:0")
	must(t, err)
	stop, cancel := context.WithCancel(context.Background())
	done := make(chan error)
	go func() { done <- w.s.serve(stop, l, 200*time.Millisecond, 3*time.Second) }()
	w.url = "http://" + l.Addr().String()
	asked := make(chan answer)
	go func() { asked <- p.ask(nil) }()
	<-started
	cancel()
	must(t, <-done)
	want(t, "began", (<-asked).status, 200)
	if c := w.one(`select trial_micros from users`); c < 4020 || c > 20_000 {
		t.Errorf("counted %d", c)
	}
	want(t, "nothing set aside", w.one(`select count(*) from usage_holds`), 0)
}

func TestChoresSayWhatNeedsALook(t *testing.T) {
	w := newWorld(t)
	must(t, w.s.Chores(context.Background()))
	if strings.Contains(w.logs.String(), `"ERROR"`) {
		t.Error("nothing's wrong yet")
	}
	w.s.db.Exec(context.Background(), `insert into crash_reports (app_version, os_version, report) select '1.2', 'iOS 26', '{}' from generate_series(1, 21)`)
	w.s.db.Exec(context.Background(), `insert into jobs (kind, payload, run_at, created_at) values ('farewell', '', now() + interval '1 hour', now() - interval '2 days')`)
	must(t, w.s.Chores(context.Background()))
	want(t, "said", strings.Count(w.logs.String(), `"ERROR"`), 2)
}

func TestOnlyTheHostsWordCountsForTheAddress(t *testing.T) {
	s := &Server{cfg: Config{IPHeader: "X-Forwarded-For"}}
	r := httptest.NewRequest("GET", "/", nil)
	r.Header.Add("X-Forwarded-For", "1.1.1.1")
	r.Header.Add("X-Forwarded-For", "2.2.2.2, 9.9.9.9")
	want(t, "address", s.ip(r), "9.9.9.9")
}

func TestLogsOnCloudRun(t *testing.T) {
	var b strings.Builder
	NewLogger(&b, true).Warn("hm")
	if !strings.Contains(b.String(), `"severity":"WARNING","message":"hm"}`) {
		t.Error(b.String())
	}
}

// MARK: Backup

func TestBackupComesBackOnANewPhone(t *testing.T) {
	w := newWorld(t)
	p, other := w.person("ana"), w.person("bo")
	var changes []record
	for i := range 499 {
		changes = append(changes, record{Kind: "food", Key: fmt.Sprint(i), Order: float64(i), Payload: json.RawMessage(fmt.Sprintf(`{"name":"rice <%d>"}`, i))})
	}
	push := func(c []record) answer {
		return w.send("POST", "/v1/sync/push", p.token, map[string]any{"changes": c}, nil)
	}
	want(t, "push", push(changes).status, 200)
	want(t, "again", push(changes).status, 200)
	push([]record{{Kind: "food", Key: "3"}, {Kind: "chat", Key: "a", Payload: json.RawMessage(`{"text":"hi"}`)}})

	fresh := w.person("ana")
	got, since, pages := map[string]string{}, int64(0), 0
	for {
		var out struct {
			Changes []record
			Rev     int64
			More    bool
		}
		must(t, json.Unmarshal([]byte(w.send("GET", fmt.Sprint("/v1/sync/pull?since=", since), fresh.token, nil, nil).body), &out))
		for _, c := range out.Changes {
			got[c.Kind+c.Key] = string(c.Payload)
		}
		since, pages = out.Rev, pages+1
		if !out.More {
			break
		}
	}
	want(t, "records", len(got), 500)
	want(t, "deleted", got["food3"], "")
	var back struct{ Name string }
	must(t, json.Unmarshal([]byte(got["food7"]), &back))
	want(t, "same", back.Name, "rice <7>")
	want(t, "rev", since, fresh.account().Rev)
	if b := w.send("GET", "/v1/sync/pull?since=0", other.token, nil, nil).body; strings.Contains(b, "rice") {
		t.Error("someone else can see it")
	}
	want(t, "readable in the database", w.one(`select count(*) from records where position('rice'::bytea in body) > 0`), 0)
	if e := w.send("GET", "/v1/account/export", p.token, nil, nil); !strings.Contains(e.body, `rice \u003c7\u003e`) {
		t.Error("export is missing something")
	}
}

func TestBackupRefusesWhatItShouldntHold(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	push := func(body string) int { return w.send("POST", "/v1/sync/push", p.token, body, nil).status }
	want(t, "Claude's working notes", push(`{"changes":[{"kind":"wire","key":"1","payload":{}}]}`), 400)
	want(t, "no key", push(`{"changes":[{"kind":"food","key":"","payload":{}}]}`), 400)
	want(t, "too big", push(`{"changes":[{"kind":"food","key":"1","payload":"`+strings.Repeat("x", mostRecord)+`"}]}`), 400)
	want(t, "way too big", push(strings.Repeat(" ", 9<<20)), 413)
	want(t, "nothing kept", w.one(`select count(*) from records`)+w.one(`select rev from users`), 0)
}

func TestPhonesPushingAtOnceNeverHideAChange(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	var wg sync.WaitGroup
	for i := range 15 {
		wg.Go(func() {
			w.send("POST", "/v1/sync/push", p.token, fmt.Sprintf(`{"changes":[{"kind":"food","key":"%d-a","payload":1},{"kind":"food","key":"%d-b","payload":2}]}`, i, i), nil)
		})
	}
	wg.Wait()
	want(t, "records", w.one(`select count(distinct rev) from records`), 30)
	want(t, "rev", p.account().Rev, 30)
}

func TestKeysCanBeRotated(t *testing.T) {
	a, b := MasterKey{1, randomBytes(32)}, MasterKey{2, randomBytes(32)}
	old := Config{MasterKeys: []MasterKey{a}}
	both := Config{MasterKeys: []MasterKey{b, a}}
	got, err := both.unwrap(old.wrap([]byte("x"), "me"), "me")
	must(t, err)
	want(t, "old still opens", string(got), "x")
	want(t, "hashes stay", string(old.keyed("p", "s")), string(both.keyed("p", "s")))
	if _, err := old.unwrap(both.wrap([]byte("x"), "me"), "me"); err == nil {
		t.Error("new shouldn't open with only the old key")
	}
	if _, err := old.unwrap(old.wrap([]byte("x"), "me"), "you"); err == nil {
		t.Error("one person's shouldn't open as another's")
	}
}

// MARK: Running it

func TestConfigRefusesAHalfSetUpServer(t *testing.T) {
	env := map[string]string{}
	load := func() string {
		_, err := LoadConfig("serve", func(k string) string { return env[k] })
		if err == nil {
			return ""
		}
		return err.Error()
	}
	for _, name := range []string{"PUBLIC_URL", "DATABASE_URL", "ANTHROPIC_API_KEY", "MASTER_KEYS", "SUPPORT_EMAIL", "LEGAL_NAME", "APPLE_SIGNIN_KEY", "APPLE_STORE_KEY"} {
		if !strings.Contains(load(), name) {
			t.Errorf("doesn't mention %s: %s", name, load())
		}
	}
	env = map[string]string{"NINES_ENV": "development", "PUBLIC_URL": "http://localhost:8080", "DATABASE_URL": "x", "ANTHROPIC_API_KEY": "x", "SUPPORT_EMAIL": "x", "LEGAL_NAME": "x", "DEV_LOGIN": "1",
		"MASTER_KEYS": "1:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="}
	want(t, "development", load(), "")
	env["FRIENDS_UNTIL"] = "next spring"
	if !strings.Contains(load(), "FRIENDS_UNTIL") {
		t.Error("took a day it can't read")
	}
	env["FRIENDS_UNTIL"] = "2027-03-31"
	want(t, "a day", load(), "")
	env["NINES_ENV"] = "production"
	for _, s := range []string{"DEV_LOGIN", "https"} {
		if !strings.Contains(load(), s) {
			t.Errorf("production should refuse %s", s)
		}
	}
}

func TestSomeCommandsNeverSeeTheKeys(t *testing.T) {
	env := map[string]string{"PUBLIC_URL": "https://nines.test", "DATABASE_URL": "x", "SUPPORT_EMAIL": "x", "LEGAL_NAME": "x"}
	for _, command := range []string{"admin", "migrate", "rotate"} {
		_, err := LoadConfig(command, func(k string) string { return env[k] })
		must(t, err)
	}
	for _, command := range []string{"serve", "chores"} {
		if _, err := LoadConfig(command, func(k string) string { return env[k] }); err == nil || !strings.Contains(err.Error(), "MASTER_KEYS") {
			t.Errorf("%s started without keys: %v", command, err)
		}
	}
}

func TestTheDatabaseHasToProveItsName(t *testing.T) {
	for address, checks := range map[string]bool{"postgres://a:b@db.test/x?sslmode=require&channel_binding=require": true, "postgres://a:b@db.test/x": true, "postgres://a:b@db.test/x?sslmode=disable": false} {
		db, err := Connect(context.Background(), address, "", true)
		must(t, err)
		c := db.Config().ConnConfig
		want(t, address, c.TLSConfig != nil && !c.TLSConfig.InsecureSkipVerify && c.TLSConfig.ServerName == "db.test", checks)
		want(t, "no way around it", len(c.Fallbacks), 0)
		db.Close()
	}
}

func TestMigratingTwiceIsFine(t *testing.T) {
	w := newWorld(t)
	var wg sync.WaitGroup
	for range 4 {
		wg.Go(func() {
			if err := Migrate(context.Background(), w.owner); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
}

func TestLimiter(t *testing.T) {
	l := newLimiter(2, time.Minute)
	now := time.Now()
	l.now = func() time.Time { return now }
	want(t, "1", l.take("a"), 0)
	want(t, "2", l.take("a"), 0)
	want(t, "wait", l.take("a").Round(time.Second), 30*time.Second)
	want(t, "someone else", l.take("b"), 0)
	now = now.Add(30 * time.Second)
	want(t, "again", l.take("a"), 0)
}

func TestPagesAndHealthAndMetrics(t *testing.T) {
	w := newWorld(t)
	for _, p := range []string{"/", "/privacy", "/terms", "/support"} {
		a := w.send("GET", p, "", nil, nil)
		if a.status != 200 || !strings.Contains(a.body, "</html>") {
			t.Errorf("%s: %d", p, a.status)
		}
	}
	want(t, "nowhere", w.send("GET", "/admin", "", nil, nil).kind(), "not_found")
	want(t, "health", w.send("GET", "/health", "", nil, nil).status, 204)
	want(t, "metrics aren't public", w.send("GET", "/metrics", "", nil, nil).status, 404)
	want(t, "crash", w.send("POST", "/v1/crashes", "", `{"app_version":"1.0","os_version":"iOS 26","report":{"x":1}}`, nil).status, 204)
	w.person("ana").ask(nil)
	w.s.housekeeping(context.Background())
	rec := httptest.NewRecorder()
	w.s.Metrics().ServeHTTP(rec, httptest.NewRequest("GET", "/metrics", nil))
	for _, m := range []string{`nines_claude_requests_total{outcome="ok"} 1`, `nines_app_crashes_total{app_version="1.0"} 1`, `nines_sign_ins_total{outcome="new"} 1`, "nines_claude_cost_usd_total 0.014", `nines_http_requests_total{route="other",status="404"} 2`, "nines_db_connections_max 8"} {
		if !strings.Contains(rec.Body.String(), m) {
			t.Errorf("metrics lack %s", m)
		}
	}
	w.s.db.Close()
	want(t, "a broken database is a plain error", w.send("GET", "/v1/account", strings.Repeat("x", 50), nil, nil).kind(), "api_error")
}
