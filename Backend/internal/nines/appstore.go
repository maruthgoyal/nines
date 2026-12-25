package nines

import (
	"context"
	"crypto/ecdsa"
	"crypto/x509"
	"crypto/x509/pkix"
	_ "embed"
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"
)

// https://www.apple.com/certificateauthority/ (Apple Root CA - G3)
//
//go:embed AppleRootCA-G3.pem
var appleRootPEM []byte

type appleRoots = *x509.CertPool

func appleRootCA() appleRoots {
	p := x509.NewCertPool()
	if !p.AppendCertsFromPEM(appleRootPEM) {
		panic("Apple's root certificate is missing")
	}
	return p
}

var (
	oidStoreLeaf  = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 11, 1}
	oidAppleInter = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 2, 1}
)

// verifyStore checks that the App Store signed this, and reads it.
func (s *Server) verifyStore(token string, into jwt.Claims) error {
	_, err := jwt.ParseWithClaims(token, into, func(t *jwt.Token) (any, error) {
		chain, _ := t.Header["x5c"].([]any)
		if len(chain) != 3 {
			return nil, errors.New("no certificate chain")
		}
		var certs []*x509.Certificate
		for _, c := range chain {
			text, _ := c.(string)
			der, err := base64.StdEncoding.DecodeString(text)
			if err != nil {
				return nil, err
			}
			cert, err := x509.ParseCertificate(der)
			if err != nil {
				return nil, err
			}
			certs = append(certs, cert)
		}
		inter := x509.NewCertPool()
		inter.AddCert(certs[1])
		if _, err := certs[0].Verify(x509.VerifyOptions{Roots: s.roots, Intermediates: inter, CurrentTime: s.now(), KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageAny}}); err != nil {
			return nil, err
		}
		// Any developer has certificates under Apple's root. These marks are only on the App Store's.
		if !marked(certs[0], oidStoreLeaf) || !marked(certs[1], oidAppleInter) {
			return nil, errors.New("not the App Store's certificate")
		}
		k, ok := certs[0].PublicKey.(*ecdsa.PublicKey)
		if !ok {
			return nil, errors.New("wrong kind of key")
		}
		return k, nil
	}, jwt.WithValidMethods([]string{"ES256"}), jwt.WithoutClaimsValidation())
	return err
}

func marked(c *x509.Certificate, oid asn1.ObjectIdentifier) bool {
	return slices.ContainsFunc(c.Extensions, func(e pkix.Extension) bool { return e.Id.Equal(oid) })
}

type millis int64

func (m millis) time() time.Time { return time.UnixMilli(int64(m)) }

type storeTransaction struct {
	jwt.RegisteredClaims
	OriginalID  string  `json:"originalTransactionId"`
	BundleID    string  `json:"bundleId"`
	ProductID   string  `json:"productId"`
	Expires     millis  `json:"expiresDate"`
	Signed      millis  `json:"signedDate"`
	Revoked     *millis `json:"revocationDate"`
	Upgraded    bool    `json:"isUpgraded"`
	Account     string  `json:"appAccountToken"`
	Environment string  `json:"environment"`
	Ownership   string  `json:"inAppOwnershipType"`
}

type storeRenewal struct {
	jwt.RegisteredClaims
	AutoRenew int     `json:"autoRenewStatus"`
	Grace     *millis `json:"gracePeriodExpiresDate"`
	Signed    millis  `json:"signedDate"`
}

func (s *Server) readTransaction(token string) (storeTransaction, error) {
	var t storeTransaction
	if err := s.verifyStore(token, &t); err != nil {
		return t, err
	}
	if t.BundleID != s.cfg.BundleID || !slices.Contains(s.cfg.Apple.Products, t.ProductID) || t.OriginalID == "" || t.Expires == 0 {
		return t, errors.New("for another app or product")
	}
	return t, nil
}

func (t storeTransaction) subscription(uid string, renewal *storeRenewal) subscription {
	sub := subscription{id: t.OriginalID, user: uid, product: t.ProductID, status: "active",
		until: t.Expires.time(), renews: true, sandbox: t.Environment != "Production", asOf: t.Signed.time(), receiptOnly: renewal == nil}
	if renewal != nil {
		sub.renews = renewal.AutoRenew == 1
		if renewal.Signed.time().After(sub.asOf) {
			sub.asOf = renewal.Signed.time()
		}
		if renewal.Grace != nil && renewal.Grace.time().After(sub.until) {
			sub.status, sub.until = "grace", renewal.Grace.time()
		}
	}
	if t.Revoked != nil {
		sub.status, sub.until, sub.renews = "refunded", t.Revoked.time(), false
	}
	return sub
}

// appleTransaction takes the App Store's signed receipt from the phone, right after a purchase and at every start.
func (s *Server) appleTransaction(w http.ResponseWriter, r *http.Request, u user) error {
	var in struct {
		Transaction string `json:"signed_transaction"`
	}
	if err := readJSON(w, r, 64<<10, &in); err != nil {
		return err
	}
	t, err := s.readTransaction(in.Transaction)
	if err != nil {
		s.signal(u.id, signalTampered)
		return &apiError{Status: 400, Type: "invalid_request_error", Message: "The App Store's receipt didn't check out.", cause: err}
	}
	var owner string
	err = s.db.QueryRow(r.Context(), `select user_id from subscriptions where id = $1`, t.OriginalID).Scan(&owner)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return err
	}
	if owner != "" && owner != u.id {
		s.signal(u.id, signalReceipt)
		return errOtherAccount
	}
	if err := s.saveSubscription(r.Context(), t.subscription(u.id, nil)); err != nil {
		return err
	}
	if owner == "" && t.Account == "" {
		// Bought with an offer code, outside the app's own button. Apple's news about it came before anyone here had it,
		// so ask whether it renews. A friend's free code shouldn't look like it's about to charge them.
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if err := s.checkStore(ctx, t.OriginalID, t.Environment != "Production"); err != nil {
			s.log.Warn("couldn't ask about a new plan", "error", err.Error())
		}
	}
	return s.getAccount(w, r, u)
}

var errOtherAccount = fail(409, "other_account", "This subscription belongs to another Nines account. Sign in with that one to use it.")

type storeNotification struct {
	jwt.RegisteredClaims
	Type    string `json:"notificationType"`
	Subtype string `json:"subtype"`
	Data    struct {
		BundleID    string `json:"bundleId"`
		Transaction string `json:"signedTransactionInfo"`
		Renewal     string `json:"signedRenewalInfo"`
	} `json:"data"`
}

func (s *Server) appStoreWebhook(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Payload string `json:"signedPayload"`
	}
	if err := readJSON(w, r, 256<<10, &in); err != nil {
		return err
	}
	refused := func(err error) error {
		s.m.webhooks.WithLabelValues("appstore", "refused").Inc()
		return &apiError{Status: 400, Type: "invalid_request_error", Message: "Not from the App Store.", cause: err}
	}
	var n storeNotification
	if err := s.verifyStore(in.Payload, &n); err != nil {
		return refused(err)
	}
	note(r.Context(), "event", strings.TrimSuffix(n.Type+"."+n.Subtype, "."))
	if n.Data.Transaction != "" {
		t, err := s.readTransaction(n.Data.Transaction)
		if err != nil {
			return refused(err)
		}
		var renewal *storeRenewal
		if n.Data.Renewal != "" {
			renewal = &storeRenewal{}
			if err := s.verifyStore(n.Data.Renewal, renewal); err != nil {
				return refused(err)
			}
		}
		if err := s.saveStoreNews(r.Context(), t, renewal); err != nil {
			s.m.webhooks.WithLabelValues("appstore", "failed").Inc()
			return err // Apple tries again
		}
	}
	s.m.webhooks.WithLabelValues("appstore", "ok").Inc()
	w.WriteHeader(200)
	return nil
}

// saveStoreNews finds whose subscription it is: whoever has it already, or else the account it was bought from.
func (s *Server) saveStoreNews(ctx context.Context, t storeTransaction, renewal *storeRenewal) error {
	var uid string
	err := s.db.QueryRow(ctx, `select user_id from subscriptions where id = $1
		union all select id from users where id::text = lower($2) limit 1`, t.OriginalID, t.Account).Scan(&uid)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil // nobody here yet; the phone sends the receipt itself
	}
	if err != nil {
		return err
	}
	return s.saveSubscription(ctx, t.subscription(uid, renewal))
}

// checkStore asks the App Store how a subscription stands.
func (s *Server) checkStore(ctx context.Context, id string, sandbox bool) error {
	if s.cfg.Apple.StoreKey == nil {
		return nil
	}
	now := s.now()
	token, err := signES256(s.cfg.Apple.StoreKey, s.cfg.Apple.StoreKeyID, jwt.MapClaims{
		"iss": s.cfg.Apple.StoreIssuer, "iat": now.Unix(), "exp": now.Add(5 * time.Minute).Unix(), "aud": "appstoreconnect-v1", "bid": s.cfg.BundleID,
	})
	if err != nil {
		return err
	}
	base := s.cfg.Apple.StoreURL
	if sandbox {
		base = s.cfg.Apple.StoreTestURL
	}
	req, err := http.NewRequestWithContext(ctx, "GET", base+"/inApps/v1/subscriptions/"+url.PathEscape(id), nil)
	if err != nil {
		return err
	}
	req.Header.Set("authorization", "Bearer "+token)
	res, err := s.out.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return fmt.Errorf("the App Store said %d", res.StatusCode)
	}
	var out struct {
		Data []struct {
			Last []struct {
				ID          string `json:"originalTransactionId"`
				Transaction string `json:"signedTransactionInfo"`
				Renewal     string `json:"signedRenewalInfo"`
			} `json:"lastTransactions"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 4<<20)).Decode(&out); err != nil {
		return err
	}
	for _, g := range out.Data {
		for _, l := range g.Last {
			if l.ID != id {
				continue
			}
			t, err := s.readTransaction(l.Transaction)
			if err != nil {
				return err
			}
			var renewal storeRenewal
			if err := s.verifyStore(l.Renewal, &renewal); err != nil {
				return err
			}
			return s.saveStoreNews(ctx, t, &renewal)
		}
	}
	return errors.New("the App Store doesn't know this subscription")
}

// MARK: Keeping it

type subscription struct {
	id, user, product, status string
	until                     time.Time
	renews, sandbox           bool
	asOf                      time.Time
	// A receipt from the phone doesn't say whether the plan renews or is in its grace period.
	receiptOnly bool
}

// saveSubscription keeps the newest news. An old receipt can't bring a refunded plan back.
func (s *Server) saveSubscription(ctx context.Context, n subscription) error {
	var refunded bool
	err := s.db.QueryRow(ctx, `with was as (select status from subscriptions where id = $1), now as (insert into subscriptions as old (id, user_id, product, status, valid_until, auto_renew, sandbox, as_of)
		values ($1, $2, $3, $4, $5, $6, $7, $8)
		on conflict (id) do update set product = excluded.product, status = excluded.status,
			valid_until = excluded.valid_until, auto_renew = excluded.auto_renew, as_of = excluded.as_of
		where old.as_of <= excluded.as_of and old.user_id = excluded.user_id
			and (not $9 or excluded.valid_until > old.valid_until or excluded.status = 'refunded')
		returning status)
		select coalesce((select status from now) = 'refunded' and coalesce((select status from was), '') <> 'refunded', false)`,
		n.id, n.user, n.product, n.status, n.until, n.renews, n.sandbox, n.asOf, n.receiptOnly).Scan(&refunded)
	if refunded {
		s.signal(n.user, signalRefund)
	}
	return err
}

// recheckSubscriptions looks again at plans that just ran out or are about to, in case news of a renewal got lost.
func (s *Server) recheckSubscriptions(ctx context.Context) {
	rows, err := s.db.Query(ctx, `select id, sandbox from subscriptions
		where auto_renew and valid_until between now() - interval '3 days' and now() + interval '6 hours' and as_of < now() - interval '1 hour' order by valid_until limit 200`)
	if err != nil {
		return
	}
	due, err := pgx.CollectRows(rows, pgx.RowToStructByPos[struct {
		ID      string
		Sandbox bool
	}])
	if err != nil {
		s.log.Error("recheck", "error", err.Error())
		return
	}
	for _, d := range due {
		outcome := "ok"
		if err := s.checkStore(ctx, d.ID, d.Sandbox); err != nil {
			outcome = "failed"
			s.log.Warn("recheck", "error", err.Error())
		}
		s.m.jobs.WithLabelValues("recheck", outcome).Inc()
	}
}
