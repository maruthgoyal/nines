package nines

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/asn1"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"log/slog"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"
)

// world is the server with a real database, and stand-ins for Apple, Stripe and Claude.
type world struct {
	t    *testing.T
	s    *Server
	url  string
	logs *syncBuffer

	mu        sync.Mutex
	appleKey  *rsa.PrivateKey
	appleDown bool
	revoked   []string
	store     storeSigner
	storeSays map[string]any // what the App Store Server API answers

	customers  map[string]bool
	subs       map[string]map[string]any
	stripeDown bool
	checkouts  []map[string]string

	claude   http.HandlerFunc
	claudeIn []map[string]any
	headers  []http.Header
}

type syncBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (b *syncBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.b.Write(p)
}
func (b *syncBuffer) String() string { b.mu.Lock(); defer b.mu.Unlock(); return b.b.String() }

func newWorld(t *testing.T, change ...func(*Config)) *world {
	t.Helper()
	base := os.Getenv("TEST_DATABASE_URL")
	if base == "" {
		t.Skip("needs TEST_DATABASE_URL")
	}
	t.Parallel()
	ctx := context.Background()
	admin, err := pgx.Connect(ctx, base)
	must(t, err)
	name := "t_" + hex.EncodeToString(randomBytes(8))
	_, err = admin.Exec(ctx, "create database "+name)
	must(t, err)
	cc, err := pgx.ParseConfig(base)
	must(t, err)
	db, err := Connect(ctx, fmt.Sprintf("host=%s port=%d user=%s password='%s' dbname=%s pool_max_conns=8", cc.Host, cc.Port, cc.User, cc.Password, name))
	must(t, err)
	must(t, Migrate(ctx, db))

	w := &world{t: t, logs: &syncBuffer{}, customers: map[string]bool{}, subs: map[string]map[string]any{}, store: newStoreSigner(t, true)}
	w.appleKey, err = rsa.GenerateKey(rand.Reader, 2048)
	must(t, err)
	apple, stripe, claude := httptest.NewServer(http.HandlerFunc(w.apple)), httptest.NewServer(http.HandlerFunc(w.stripe)), httptest.NewServer(http.HandlerFunc(w.anthropic))
	w.claude = reply(tokens{Input: 1000, Output: 500})
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	must(t, err)

	cfg := Config{
		Env: "development", PublicURL: "https://nines.test", BundleID: "com.maruthgoyal.nines", SupportEmail: "help@nines.test", LegalName: "Nines Test", DevLogin: true,
		MasterKeys: []MasterKey{{1, randomBytes(32)}},
		Apple: AppleConfig{TeamID: "TEAM", SignInKeyID: "K1", SignInKey: k, StoreKeyID: "K2", StoreIssuer: "iss", StoreKey: k,
			Products: []string{"com.maruthgoyal.nines.monthly", "com.maruthgoyal.nines.yearly"},
			JWKSURL:  apple.URL + "/keys", TokenURL: apple.URL + "/token", RevokeURL: apple.URL + "/revoke", StoreURL: apple.URL + "/store", StoreTestURL: apple.URL + "/store"},
		Stripe: StripeConfig{Key: "sk_test", WebhookSecret: "whsec", PriceMonthly: "price_m", PriceYearly: "price_y", LinkInApp: true, BaseURL: stripe.URL},
		Claude: ClaudeConfig{Key: "sk-ant-secret", BaseURL: claude.URL, Models: []string{"claude-opus-5-6"}, TrialMicros: 2_000_000, MonthlyMicros: 12_000_000},
	}
	for _, c := range change {
		c(&cfg)
	}
	w.s = New(cfg, db, slog.New(slog.NewJSONHandler(w.logs, nil)))
	w.s.byIP = newLimiter(10_000, time.Second)
	w.s.roots = w.store.roots
	front := httptest.NewServer(w.s.Handler())
	w.url = front.URL
	t.Cleanup(func() {
		front.Close()
		claude.Close()
		stripe.Close()
		apple.Close()
		db.Close()
		admin.Exec(ctx, "drop database "+name+" with (force)")
		admin.Close(ctx)
		if t.Failed() {
			t.Log(w.logs.String())
		}
	})
	return w
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

// MARK: Stand-ins

func (w *world) apple(rw http.ResponseWriter, r *http.Request) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.appleDown {
		http.Error(rw, "down", 503)
		return
	}
	switch {
	case r.URL.Path == "/keys":
		k := w.appleKey.PublicKey
		json.NewEncoder(rw).Encode(map[string]any{"keys": []any{map[string]string{"kid": "A", "kty": "RSA",
			"n": base64.RawURLEncoding.EncodeToString(k.N.Bytes()), "e": base64.RawURLEncoding.EncodeToString(big.NewInt(int64(k.E)).Bytes())}}})
	case r.URL.Path == "/token":
		json.NewEncoder(rw).Encode(map[string]string{"refresh_token": "refresh-" + r.FormValue("code")})
	case r.URL.Path == "/revoke":
		w.revoked = append(w.revoked, r.FormValue("token"))
	case strings.HasPrefix(r.URL.Path, "/store/"):
		json.NewEncoder(rw).Encode(w.storeSays)
	}
}

func (w *world) identityToken(sub, nonce string, change func(jwt.MapClaims)) string {
	c := jwt.MapClaims{"iss": "https://appleid.apple.com", "aud": "com.maruthgoyal.nines", "sub": sub, "email": sub + "@privaterelay.appleid.com",
		"exp": time.Now().Add(5 * time.Minute).Unix(), "nonce": hex.EncodeToString(hash(nonce))}
	if change != nil {
		change(c)
	}
	t := jwt.NewWithClaims(jwt.SigningMethodRS256, c)
	t.Header["kid"] = "A"
	s, err := t.SignedString(w.appleKey)
	must(w.t, err)
	return s
}

func (w *world) stripe(rw http.ResponseWriter, r *http.Request) {
	w.mu.Lock()
	defer w.mu.Unlock()
	r.ParseForm()
	refuse := func(status int) {
		rw.WriteHeader(status)
		io.WriteString(rw, `{"error":{"type":"invalid_request_error","message":"no"}}`)
	}
	if w.stripeDown {
		refuse(500)
		return
	}
	if r.Header.Get("authorization") != "Bearer sk_test" || r.Header.Get("stripe-version") != stripeVersion {
		refuse(401)
		return
	}
	id := r.URL.Path[strings.LastIndex(r.URL.Path, "/")+1:]
	switch {
	case r.Method == "POST" && r.URL.Path == "/v1/customers":
		id = "cus_" + r.PostForm.Get("metadata[user_id]")
		w.customers[id] = true
		json.NewEncoder(rw).Encode(map[string]string{"id": id})
	case r.Method == "POST" && r.URL.Path == "/v1/checkout/sessions":
		f := map[string]string{}
		for k := range r.PostForm {
			f[k] = r.PostForm.Get(k)
		}
		w.checkouts = append(w.checkouts, f)
		io.WriteString(rw, `{"id":"cs_1","url":"https://checkout.stripe.com/c/cs_1"}`)
	case r.Method == "POST" && r.URL.Path == "/v1/billing_portal/sessions":
		io.WriteString(rw, `{"url":"https://billing.stripe.com/p/1"}`)
	case r.Method == "DELETE" && w.customers[id]:
		delete(w.customers, id)
		for _, s := range w.subs {
			if s["customer"] == id {
				s["status"] = "canceled"
			}
		}
		io.WriteString(rw, `{"deleted":true}`)
	case r.Method == "GET" && w.subs[id] != nil:
		json.NewEncoder(rw).Encode(w.subs[id])
	default:
		refuse(404)
	}
}

func (w *world) setStripe(id, uid, status string, start, end time.Time, cancel bool) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.subs[id] = map[string]any{"id": id, "status": status, "customer": "cus_" + uid, "cancel_at_period_end": cancel, "livemode": true,
		"items": map[string]any{"data": []any{map[string]any{"current_period_start": start.Unix(), "current_period_end": end.Unix(), "price": map[string]string{"id": "price_m"}}}}}
}

func (w *world) stripeEvent(kind, object string) int {
	body := fmt.Sprintf(`{"id":"evt_1","type":%q,"data":{"object":%s}}`, kind, object)
	return w.send("POST", "/webhooks/stripe", "", body, map[string]string{"stripe-signature": stripeSignature(body, "whsec", time.Now())}).status
}

func (w *world) anthropic(rw http.ResponseWriter, r *http.Request) {
	var in map[string]any
	json.NewDecoder(r.Body).Decode(&in)
	w.mu.Lock()
	w.claudeIn, w.headers = append(w.claudeIn, in), append(w.headers, r.Header.Clone())
	h := w.claude
	w.mu.Unlock()
	h(rw, r)
}

func (w *world) setClaude(h http.HandlerFunc) { w.mu.Lock(); w.claude = h; w.mu.Unlock() }

func event(rw io.Writer, kind string, v string) { fmt.Fprintf(rw, "event: %s\ndata: %s\n\n", kind, v) }

func reply(t tokens) http.HandlerFunc {
	return func(rw http.ResponseWriter, r *http.Request) {
		rw.Header().Set("request-id", "req_claude")
		event(rw, "message_start", fmt.Sprintf(`{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":%d,"output_tokens":1}}}`, t.Input))
		event(rw, "content_block_start", `{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}`)
		event(rw, "content_block_delta", `{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"let's go"}}`)
		event(rw, "message_delta", fmt.Sprintf(`{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":%d,"server_tool_use":{"web_search_requests":%d}}}`, t.Output, t.Server.Searches))
		event(rw, "message_stop", `{"type":"message_stop"}`)
	}
}

// storeSigner signs like the App Store, under a root made for the test.
type storeSigner struct {
	key   *ecdsa.PrivateKey
	x5c   []string
	roots *x509.CertPool
}

func newStoreSigner(t *testing.T, marks bool) storeSigner {
	mk := func(serial int64, ca bool, oid asn1.ObjectIdentifier, parent *x509.Certificate, by *ecdsa.PrivateKey) (*x509.Certificate, *ecdsa.PrivateKey) {
		k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		must(t, err)
		c := &x509.Certificate{SerialNumber: big.NewInt(serial), Subject: pkix.Name{CommonName: fmt.Sprint(serial)}, NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(1000 * time.Hour), IsCA: ca, BasicConstraintsValid: true}
		if ca {
			c.KeyUsage = x509.KeyUsageCertSign
		}
		if oid != nil && marks {
			c.ExtraExtensions = []pkix.Extension{{Id: oid, Value: []byte{5, 0}}}
		}
		if parent == nil {
			parent, by = c, k
		}
		der, err := x509.CreateCertificate(rand.Reader, c, parent, &k.PublicKey, by)
		must(t, err)
		out, err := x509.ParseCertificate(der)
		must(t, err)
		return out, k
	}
	root, rk := mk(1, true, nil, nil, nil)
	inter, ik := mk(2, true, oidAppleInter, root, rk)
	leaf, lk := mk(3, false, oidStoreLeaf, inter, ik)
	s := storeSigner{key: lk, roots: x509.NewCertPool()}
	s.roots.AddCert(root)
	for _, c := range []*x509.Certificate{leaf, inter, root} {
		s.x5c = append(s.x5c, base64.StdEncoding.EncodeToString(c.Raw))
	}
	return s
}

func (s storeSigner) sign(t *testing.T, c jwt.MapClaims) string {
	k := jwt.NewWithClaims(jwt.SigningMethodES256, c)
	k.Header["x5c"] = s.x5c
	out, err := k.SignedString(s.key)
	must(t, err)
	return out
}

func (w *world) receipt(id, uid string, expires, signed time.Time, change jwt.MapClaims) string {
	c := jwt.MapClaims{"originalTransactionId": id, "bundleId": "com.maruthgoyal.nines", "productId": "com.maruthgoyal.nines.monthly",
		"expiresDate": expires.UnixMilli(), "signedDate": signed.UnixMilli(), "appAccountToken": uid, "environment": "Production"}
	for k, v := range change {
		c[k] = v
	}
	return w.store.sign(w.t, c)
}

func (w *world) storeNews(kind, receipt string, renewal jwt.MapClaims) int {
	data := map[string]any{"bundleId": "com.maruthgoyal.nines", "signedTransactionInfo": receipt}
	if renewal != nil {
		data["signedRenewalInfo"] = w.store.sign(w.t, renewal)
	}
	p := w.store.sign(w.t, jwt.MapClaims{"notificationType": kind, "data": data})
	return w.send("POST", "/webhooks/appstore", "", map[string]string{"signedPayload": p}, nil).status
}

// MARK: The phone

type answer struct {
	status int
	body   string
	header http.Header
}

func (a answer) kind() string {
	var e struct{ Error struct{ Type string } }
	json.Unmarshal([]byte(a.body), &e)
	return e.Error.Type
}

func (w *world) send(method, path, token string, body any, headers map[string]string) answer {
	w.t.Helper()
	var b []byte
	switch v := body.(type) {
	case nil:
	case string:
		b = []byte(v)
	default:
		var err error
		b, err = json.Marshal(v)
		must(w.t, err)
	}
	req, err := http.NewRequest(method, w.url+path, bytes.NewReader(b))
	must(w.t, err)
	if token != "" {
		req.Header.Set("authorization", "Bearer "+token)
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	res, err := http.DefaultClient.Do(req)
	must(w.t, err)
	defer res.Body.Close()
	out, _ := io.ReadAll(res.Body)
	return answer{res.StatusCode, string(out), res.Header}
}

type phone struct {
	w         *world
	token, id string
}

// person signs in and agrees to the terms.
func (w *world) person(name string) phone {
	w.t.Helper()
	nonce := hex.EncodeToString(randomBytes(16))
	a := w.send("POST", "/v1/auth/apple", "", signInRequest{w.identityToken(name, nonce, nil), "code-" + name, nonce, "iPhone"}, nil)
	if a.status != 200 {
		w.t.Fatalf("sign-in: %d %s", a.status, a.body)
	}
	var in signInResponse
	must(w.t, json.Unmarshal([]byte(a.body), &in))
	p := phone{w, in.Token, in.Account.ID}
	p.w.send("POST", "/v1/account/consent", p.token, nil, nil)
	return p
}

func (p phone) account() account {
	p.w.t.Helper()
	a := p.w.send("GET", "/v1/account", p.token, nil, nil)
	if a.status != 200 {
		p.w.t.Fatalf("account: %d %s", a.status, a.body)
	}
	var out account
	must(p.w.t, json.Unmarshal([]byte(a.body), &out))
	return out
}

func (p phone) ask(change map[string]any) answer {
	b := map[string]any{"model": "claude-opus-5-6", "max_tokens": 32000, "stream": true, "fallbacks": "default",
		"messages": []any{map[string]any{"role": "user", "content": "my secret knee <pain>"}},
		"tools":    []any{map[string]any{"name": "log", "input_schema": map[string]string{"type": "object"}}, map[string]any{"type": "web_search_20260318", "name": "web_search", "max_uses": 6}}}
	for k, v := range change {
		b[k] = v
	}
	return p.w.send("POST", "/v1/messages", p.token, b, map[string]string{"anthropic-version": "2026-10-21", "anthropic-beta": "server-side-fallback-2026-07-01, something-costly"})
}

func (w *world) one(sql string, args ...any) int64 {
	w.t.Helper()
	var n int64
	must(w.t, w.s.db.QueryRow(context.Background(), sql, args...).Scan(&n))
	return n
}

func certFingerprint(t *testing.T) string {
	b, _ := pem.Decode(appleRootPEM)
	if b == nil {
		t.Fatal("no certificate")
	}
	return hex.EncodeToString(hash(string(b.Bytes)))
}
