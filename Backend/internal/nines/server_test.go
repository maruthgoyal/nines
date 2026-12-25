package nines

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

func stripeSignature(body, secret string, at time.Time) string {
	m := hmac.New(sha256.New, []byte(secret))
	fmt.Fprintf(m, "%d.%s", at.Unix(), body)
	return fmt.Sprintf("t=%d,v1=%s", at.Unix(), hex.EncodeToString(m.Sum(nil)))
}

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

func TestDeletingRemovesEverythingAndTellsAppleAndStripe(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.s.db.Exec(context.Background(), `update users set stripe_customer_id = 'cus_' || id`)
	w.customers["cus_"+p.id] = true
	w.setStripe("sub_1", p.id, "active", time.Now(), time.Now().Add(time.Hour), false)
	w.stripeEvent("customer.subscription.created", `{"id":"sub_1"}`)
	p.ask(nil)
	w.send("POST", "/v1/sync/push", p.token, `{"changes":[{"kind":"food","key":"1","payload":{"a":1}}]}`, nil)

	w.stripeDown = true
	want(t, "deleted", w.send("DELETE", "/v1/account", p.token, nil, nil).status, 204)
	for _, table := range []string{"users", "sessions", "records", "subscriptions", "usage_months", "usage_holds"} {
		want(t, table, w.one(`select count(*) from `+table), 0)
	}
	want(t, "signed out", w.send("GET", "/v1/account", p.token, nil, nil).status, 401)
	did, err := w.s.workOnce(context.Background())
	must(t, err)
	want(t, "tried", did, true)
	want(t, "kept for later", w.one(`select count(*) from jobs where attempts = 1 and run_at > now()`), 1)
	w.stripeDown = false
	w.s.db.Exec(context.Background(), `update jobs set run_at = now()`)
	_, err = w.s.workOnce(context.Background())
	must(t, err)
	want(t, "done", w.one(`select count(*) from jobs`), 0)
	want(t, "customer gone", len(w.customers), 0)
	want(t, "subscription ended", w.subs["sub_1"]["status"].(string), "canceled")
	want(t, "Apple told", w.revoked[len(w.revoked)-1], "refresh-code-ana")
	// Late news about someone who left is fine.
	want(t, "late news", w.stripeEvent("customer.subscription.deleted", `{"id":"sub_1"}`), 200)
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

func TestNothingIsSentWithoutConsent(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.s.db.Exec(context.Background(), `update users set consent_version = 0`)
	want(t, "coach", p.ask(nil).kind(), "consent_required")
	want(t, "backup", w.send("POST", "/v1/sync/push", p.token, `{"changes":[]}`, nil).kind(), "consent_required")
	want(t, "reached Claude", len(w.claudeIn), 0)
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
	w := newWorld(t)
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

func TestHangingUpStillCounts(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	w.setClaude(func(rw http.ResponseWriter, r *http.Request) {
		event(rw, "message_start", `{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":1000,"output_tokens":1}}}`)
		for r.Context().Err() == nil {
			event(rw, "content_block_delta", `{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"`+strings.Repeat("la ", 100)+`"}}`)
			rw.(http.Flusher).Flush()
			time.Sleep(5 * time.Millisecond)
		}
	})
	ctx, hangUp := context.WithCancel(context.Background())
	req, _ := http.NewRequestWithContext(ctx, "POST", w.url+"/v1/messages", strings.NewReader(`{"model":"claude-opus-5-6","max_tokens":100,"stream":true,"messages":[]}`))
	req.Header.Set("authorization", "Bearer "+p.token)
	req.Header.Set("anthropic-version", "2026-10-21")
	res, err := http.DefaultClient.Do(req)
	must(t, err)
	io.ReadFull(res.Body, make([]byte, 4000))
	hangUp()
	for range 200 {
		if w.one(`select count(*) from usage_holds`) == 0 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
	if c := w.one(`select trial_micros from users`); c < 4000+20*900 || c > 1_000_000 {
		t.Errorf("counted %d", c)
	}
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
		{429, `{"error":{"type":"rate_limit_error","message":"slow down"}}`, 529, "overloaded_error"},
		{529, `{"error":{"type":"overloaded_error","message":"busy"}}`, 529, "overloaded_error"},
		{400, `{"error":{"type":"invalid_request_error","message":"thinking blocks changed"}}`, 400, "invalid_request_error"},
	} {
		w.setClaude(func(rw http.ResponseWriter, r *http.Request) { rw.WriteHeader(c.status); io.WriteString(rw, c.body) })
		a := p.ask(nil)
		want(t, c.body, a.status, c.want)
		want(t, c.body, a.kind(), c.kind)
		if strings.Contains(a.body, "credit balance") || strings.Contains(a.body, "x-api-key") {
			t.Errorf("told the phone too much: %s", a.body)
		}
	}
	want(t, "free", w.one(`select trial_micros from users`), 0)
	want(t, "holds", w.one(`select count(*) from usage_holds`), 0)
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

func TestLostNewsIsFound(t *testing.T) {
	w := newWorld(t)
	a, b := w.person("ana"), w.person("bo")
	now := time.Now()
	w.storeNews("SUBSCRIBED", w.receipt("1", a.id, now.Add(-time.Minute), now.Add(-3*time.Hour), nil), jwt.MapClaims{"autoRenewStatus": 1, "signedDate": now.Add(-3 * time.Hour).UnixMilli()})
	w.mu.Lock()
	w.storeSays = map[string]any{"data": []any{map[string]any{"lastTransactions": []any{map[string]any{"originalTransactionId": "1",
		"signedTransactionInfo": w.receipt("1", a.id, now.Add(720*time.Hour), now, nil), "signedRenewalInfo": w.store.sign(t, jwt.MapClaims{"autoRenewStatus": 1, "signedDate": now.UnixMilli()})}}}}}
	w.mu.Unlock()
	w.s.db.Exec(context.Background(), `update users set stripe_customer_id = 'cus_' || id where id = $1`, b.id)
	w.setStripe("sub_1", b.id, "active", now.Add(-720*time.Hour), now.Add(-7*time.Hour), false)
	w.stripeEvent("customer.subscription.updated", `{"id":"sub_1"}`)
	w.s.db.Exec(context.Background(), `update subscriptions set as_of = now() - interval '2 hours' where provider = 'stripe'`)
	w.setStripe("sub_1", b.id, "active", now, now.Add(720*time.Hour), false)
	want(t, "ana ran out", a.account().Plan.Source, "trial")
	want(t, "bo ran out", b.account().Plan.Source, "trial")
	w.s.recheckSubscriptions(context.Background())
	want(t, "ana", a.account().Plan.Source, "apple")
	want(t, "bo", b.account().Plan.Source, "stripe")
}

func TestAppleRootIsTheRealOne(t *testing.T) {
	want(t, "fingerprint", certFingerprint(t), "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179")
}

// MARK: Stripe

func TestWebCheckoutAndItsWholeLife(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	buy := func(store string) answer {
		return w.send("POST", "/v1/billing/stripe/checkout", p.token, map[string]string{"plan": "monthly", "storefront": store}, nil)
	}
	want(t, "outside the US", buy("DEU").status, 403)
	want(t, "no plan to manage", w.send("POST", "/v1/billing/stripe/portal", p.token, nil, nil).status, 404)
	a := buy("USA")
	want(t, "US", a.status, 200)
	if !strings.Contains(a.body, "https://checkout.stripe.com/") {
		t.Error(a.body)
	}
	want(t, "price", w.checkouts[0]["line_items[0][price]"], "price_m")
	want(t, "whose", w.checkouts[0]["subscription_data[metadata][user_id]"], p.id)

	now := time.Now()
	w.setStripe("sub_1", p.id, "active", now, now.Add(720*time.Hour), false)
	want(t, "paid", w.stripeEvent("checkout.session.completed", `{"id":"cs_1","object":"checkout.session","subscription":"sub_1"}`), 200)
	want(t, "source", p.account().Plan.Source, "stripe")
	want(t, "only one plan", buy("USA").kind(), "already_subscribed")
	want(t, "portal", w.send("POST", "/v1/billing/stripe/portal", p.token, nil, nil).status, 200)

	w.setStripe("sub_1", p.id, "active", now, now.Add(720*time.Hour), true)
	w.stripeEvent("customer.subscription.updated", `{"id":"sub_1"}`)
	cancelled := p.account().Plan
	want(t, "cancelled, still works", cancelled.Source+" "+cancelled.Product, "stripe monthly")
	want(t, "renews", cancelled.Renews, false)
	want(t, "until", cancelled.ValidUntil.Unix(), now.Add(720*time.Hour).Unix())

	w.setStripe("sub_1", p.id, "past_due", now, now.Add(720*time.Hour), false)
	w.stripeEvent("customer.subscription.updated", `{"id":"sub_1"}`)
	until := *p.account().Plan.ValidUntil
	want(t, "a week to fix the card", until.Sub(now).Round(time.Hour), 7*24*time.Hour)

	// An old "it's active" arriving last changes nothing, because Stripe is asked again.
	w.setStripe("sub_1", p.id, "canceled", now, now.Add(720*time.Hour), false)
	w.stripeEvent("customer.subscription.updated", `{"id":"sub_1","status":"active"}`)
	want(t, "ended", p.account().Plan.Source, "trial")
}

func TestStripeNewsMustBeSigned(t *testing.T) {
	w := newWorld(t)
	body := `{"type":"customer.subscription.updated","data":{"object":{"id":"sub_1"}}}`
	for name, sig := range map[string]string{
		"nothing": "", "wrong secret": stripeSignature(body, "other", time.Now()), "old": stripeSignature(body, "whsec", time.Now().Add(-10*time.Minute)), "another body": stripeSignature("{}", "whsec", time.Now()),
	} {
		want(t, name, w.send("POST", "/webhooks/stripe", "", body, map[string]string{"stripe-signature": sig}).status, 400)
	}
	w.stripeDown = true
	want(t, "Stripe should try again", w.stripeEvent("customer.subscription.updated", `{"id":"sub_1"}`), 500)
}

func TestTheWebCheckoutHasASwitch(t *testing.T) {
	w := newWorld(t, func(c *Config) { c.Stripe.LinkInApp = false })
	p := w.person("ana")
	want(t, "app doesn't show it", p.account().WebCheckout, false)
	want(t, "server refuses it", w.send("POST", "/v1/billing/stripe/checkout", p.token, `{"plan":"monthly","storefront":"USA"}`, nil).status, 404)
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
	for i := range 20 {
		wg.Go(func() {
			w.send("POST", "/v1/sync/push", p.token, fmt.Sprintf(`{"changes":[{"kind":"food","key":"%d-a","payload":1},{"kind":"food","key":"%d-b","payload":2}]}`, i, i), nil)
		})
	}
	wg.Wait()
	want(t, "records", w.one(`select count(distinct rev) from records`), 40)
	want(t, "rev", p.account().Rev, 40)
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
		_, err := LoadConfig(func(k string) string { return env[k] })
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
	env["STRIPE_SECRET_KEY"] = "sk"
	if !strings.Contains(load(), "STRIPE_WEBHOOK_SECRET") {
		t.Error("half of Stripe should be refused")
	}
	env["NINES_ENV"] = "production"
	for _, s := range []string{"DEV_LOGIN", "https"} {
		if !strings.Contains(load(), s) {
			t.Errorf("production should refuse %s", s)
		}
	}
}

func TestMigratingTwiceIsFine(t *testing.T) {
	w := newWorld(t)
	var wg sync.WaitGroup
	for range 4 {
		wg.Go(func() {
			if err := Migrate(context.Background(), w.s.db); err != nil {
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
	for _, p := range []string{"/", "/privacy", "/terms", "/support", "/billing/done", "/billing/cancelled"} {
		a := w.send("GET", p, "", nil, nil)
		if a.status != 200 || !strings.Contains(a.body, "</html>") {
			t.Errorf("%s: %d", p, a.status)
		}
	}
	want(t, "nowhere", w.send("GET", "/admin", "", nil, nil).kind(), "not_found")
	want(t, "health", w.send("GET", "/healthz", "", nil, nil).status, 204)
	want(t, "ready", w.send("GET", "/readyz", "", nil, nil).status, 204)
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
	want(t, "not ready without the database", w.send("GET", "/readyz", "", nil, nil).status, 503)
	want(t, "a broken database is a plain error", w.send("GET", "/v1/account", strings.Repeat("x", 50), nil, nil).kind(), "api_error")
}
