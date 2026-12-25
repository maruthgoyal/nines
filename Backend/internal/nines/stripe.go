package nines

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

const (
	stripeVersion = "2026-12-16.endive"
	// How long the coach keeps working while Stripe retries a card that failed.
	stripeGrace = 7 * 24 * time.Hour
	// A renewal's news can be late. Nobody should lose their coach over that.
	renewalSlack = 6 * time.Hour
)

type stripeError struct {
	status  int
	Type    string
	Code    string
	Message string
}

func (e *stripeError) Error() string {
	return fmt.Sprintf("stripe said %d %s %s: %s", e.status, e.Type, e.Code, e.Message)
}

func (s *Server) stripe(ctx context.Context, method, path string, form url.Values, once string, into any) error {
	req, err := http.NewRequestWithContext(ctx, method, s.cfg.Stripe.BaseURL+path, strings.NewReader(form.Encode()))
	if err != nil {
		return err
	}
	req.Header.Set("authorization", "Bearer "+s.cfg.Stripe.Key)
	req.Header.Set("stripe-version", stripeVersion)
	if method == "POST" {
		req.Header.Set("content-type", "application/x-www-form-urlencoded")
	}
	if once != "" {
		req.Header.Set("idempotency-key", once)
	}
	res, err := s.out.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, 4<<20))
	if err != nil {
		return err
	}
	if res.StatusCode >= 300 {
		var e struct{ Error stripeError }
		json.Unmarshal(b, &e)
		e.Error.status = res.StatusCode
		return &e.Error
	}
	if into == nil {
		return nil
	}
	return json.Unmarshal(b, into)
}

func stripeDown(err error) error {
	return &apiError{Status: 502, Type: "billing_unavailable", Message: "Billing isn't answering. Try again in a minute.", cause: err}
}

func (s *Server) stripeCheckout(w http.ResponseWriter, r *http.Request, u user) error {
	if !s.cfg.Stripe.on() || !s.cfg.Stripe.LinkInApp {
		return fail(404, "not_found", "Web checkout is off.")
	}
	var in struct{ Plan, Storefront string }
	if err := readJSON(w, r, 4<<10, &in); err != nil {
		return err
	}
	// App Review Guideline 3.1.1(a): links to other ways to pay are free to use on the US storefront only.
	if in.Storefront != "USA" {
		return fail(403, "not_available", "Web checkout is only for the US App Store.")
	}
	price := map[string]string{"monthly": s.cfg.Stripe.PriceMonthly, "yearly": s.cfg.Stripe.PriceYearly}[in.Plan]
	if price == "" {
		return fail(400, "invalid_request_error", "Pick monthly or yearly.")
	}
	ctx := r.Context()
	p, err := s.plan(ctx, s.db, u.id)
	if err != nil {
		return err
	}
	if p.Source != "trial" {
		return fail(409, "already_subscribed", "You already have a plan.")
	}
	var email string
	var customer *string
	if err := s.db.QueryRow(ctx, `select coalesce(email, ''), stripe_customer_id from users where id = $1`, u.id).Scan(&email, &customer); err != nil {
		return err
	}
	if customer == nil {
		form := url.Values{"metadata[user_id]": {u.id}}
		if email != "" {
			form.Set("email", email)
		}
		var c struct{ ID string }
		if err := s.stripe(ctx, "POST", "/v1/customers", form, "customer-"+u.id, &c); err != nil {
			return stripeDown(err)
		}
		if err := s.db.QueryRow(ctx, `update users set stripe_customer_id = coalesce(stripe_customer_id, $2) where id = $1 returning stripe_customer_id`, u.id, c.ID).Scan(&customer); err != nil {
			return err
		}
	}
	form := url.Values{
		"mode": {"subscription"}, "customer": {*customer}, "client_reference_id": {u.id},
		"line_items[0][price]": {price}, "line_items[0][quantity]": {"1"},
		"subscription_data[metadata][user_id]": {u.id},
		"success_url":                          {s.cfg.PublicURL + "/billing/done"},
		"cancel_url":                           {s.cfg.PublicURL + "/billing/cancelled"},
		"expires_at":                           {strconv.FormatInt(s.now().Add(time.Hour).Unix(), 10)},
	}
	if s.cfg.Stripe.AutomaticTax {
		form.Set("automatic_tax[enabled]", "true")
		form.Set("customer_update[address]", "auto")
	}
	var c struct{ URL string }
	if err := s.stripe(ctx, "POST", "/v1/checkout/sessions", form, "", &c); err != nil {
		return stripeDown(err)
	}
	return writeJSON(w, 200, map[string]string{"url": c.URL})
}

func (s *Server) stripePortal(w http.ResponseWriter, r *http.Request, u user) error {
	var customer *string
	if err := s.db.QueryRow(r.Context(), `select stripe_customer_id from users where id = $1`, u.id).Scan(&customer); err != nil {
		return err
	}
	if customer == nil || !s.cfg.Stripe.on() {
		return fail(404, "not_found", "There's no web plan on this account.")
	}
	var p struct{ URL string }
	if err := s.stripe(r.Context(), "POST", "/v1/billing_portal/sessions", url.Values{"customer": {*customer}, "return_url": {s.cfg.PublicURL + "/billing/done"}}, "", &p); err != nil {
		return stripeDown(err)
	}
	return writeJSON(w, 200, map[string]string{"url": p.URL})
}

// stripeForget deletes the customer, which also ends their subscriptions right away.
func (s *Server) stripeForget(ctx context.Context, customer string) error {
	if !s.cfg.Stripe.on() {
		return errors.New("Stripe is off, but someone with a Stripe plan left")
	}
	err := s.stripe(ctx, "DELETE", "/v1/customers/"+url.PathEscape(customer), nil, "", nil)
	var e *stripeError
	if errors.As(err, &e) && e.status == 404 {
		return nil
	}
	return err
}

func (s *Server) stripeWebhook(w http.ResponseWriter, r *http.Request) error {
	if !s.cfg.Stripe.on() {
		return fail(404, "not_found", "Stripe is off.")
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
	if err != nil {
		return fail(400, "invalid_request_error", "The request broke off.")
	}
	if !signedByStripe(body, r.Header.Get("stripe-signature"), s.cfg.Stripe.WebhookSecret, s.now()) {
		s.m.webhooks.WithLabelValues("stripe", "refused").Inc()
		return fail(400, "invalid_request_error", "Not from Stripe.")
	}
	var e struct {
		ID, Type string
		Data     struct {
			Object struct {
				ID           string
				Object       string
				Subscription json.RawMessage
			}
		}
	}
	if err := json.Unmarshal(body, &e); err != nil {
		return fail(400, "invalid_request_error", "No event.")
	}
	note(r.Context(), "event", e.Type)
	var sub string
	switch {
	case strings.HasPrefix(e.Type, "customer.subscription."):
		sub = e.Data.Object.ID
	case e.Type == "checkout.session.completed":
		json.Unmarshal(e.Data.Object.Subscription, &sub)
	}
	if sub != "" {
		// Events can come late or in the wrong order, so they only say what to look at.
		if err := s.checkStripe(r.Context(), sub); err != nil {
			s.m.webhooks.WithLabelValues("stripe", "failed").Inc()
			return err // Stripe tries again
		}
	}
	s.m.webhooks.WithLabelValues("stripe", "ok").Inc()
	w.WriteHeader(200)
	return nil
}

func signedByStripe(body []byte, header, secret string, now time.Time) bool {
	var at string
	var sigs []string
	for _, p := range strings.Split(header, ",") {
		k, v, _ := strings.Cut(strings.TrimSpace(p), "=")
		switch k {
		case "t":
			at = v
		case "v1":
			sigs = append(sigs, v)
		}
	}
	sec, err := strconv.ParseInt(at, 10, 64)
	if err != nil || now.Sub(time.Unix(sec, 0)).Abs() > 5*time.Minute {
		return false
	}
	m := hmac.New(sha256.New, []byte(secret))
	m.Write([]byte(at + "."))
	m.Write(body)
	want := m.Sum(nil)
	for _, v := range sigs {
		if got, err := hex.DecodeString(v); err == nil && hmac.Equal(got, want) {
			return true
		}
	}
	return false
}

type stripeSubscription struct {
	ID                string
	Status            string
	Customer          string
	CancelAtPeriodEnd bool   `json:"cancel_at_period_end"`
	CancelAt          *int64 `json:"cancel_at"`
	Livemode          bool
	Metadata          map[string]string
	Items             struct {
		Data []struct {
			Start int64 `json:"current_period_start"`
			End   int64 `json:"current_period_end"`
			Price struct {
				ID string
			}
		}
	}
}

// checkStripe asks Stripe how a subscription stands and saves the answer.
func (s *Server) checkStripe(ctx context.Context, id string) error {
	asked := s.now()
	var sub stripeSubscription
	err := s.stripe(ctx, "GET", "/v1/subscriptions/"+url.PathEscape(id), nil, "", &sub)
	var e *stripeError
	if errors.As(err, &e) && e.status == 404 {
		_, err = s.db.Exec(ctx, `update subscriptions set status = 'gone', valid_until = least(valid_until, now()), auto_renew = false, as_of = $2 where provider = 'stripe' and external_id = $1`, id, asked)
		return err
	}
	if err != nil {
		return err
	}
	if len(sub.Items.Data) == 0 {
		return fmt.Errorf("stripe subscription %s has no items", id)
	}
	item := sub.Items.Data[0]
	product := map[string]string{s.cfg.Stripe.PriceMonthly: "monthly", s.cfg.Stripe.PriceYearly: "yearly"}[item.Price.ID]
	if product == "" {
		product = "other" // an old price they're still paying
	}
	renews := !sub.CancelAtPeriodEnd && sub.CancelAt == nil
	until := asked
	switch sub.Status {
	case "active", "trialing":
		until = time.Unix(item.End, 0)
		if renews {
			until = until.Add(renewalSlack)
		}
	case "past_due":
		// The unpaid period has already begun.
		until = time.Unix(item.Start, 0).Add(stripeGrace)
	default: // canceled, unpaid, incomplete, paused
		renews = false
	}
	var uid string
	err = s.db.QueryRow(ctx, `select id from users where stripe_customer_id = $1`, sub.Customer).Scan(&uid)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil // deleted their account; the farewell job ends the subscription
	}
	if err != nil {
		return err
	}
	return s.saveSubscription(ctx, s.db, subscription{provider: "stripe", id: sub.ID, user: uid, product: product, status: sub.Status, until: until, renews: renews, sandbox: !sub.Livemode, asOf: asked})
}
