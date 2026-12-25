package nines

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"
)

// MARK: Signing in

type signInRequest struct {
	IdentityToken     string `json:"identity_token"`
	AuthorizationCode string `json:"authorization_code"`
	Nonce             string `json:"nonce"`
	Device            string `json:"device"`
}

type signInResponse struct {
	Token   string  `json:"token"`
	Account account `json:"account"`
}

func (s *Server) signInWithApple(w http.ResponseWriter, r *http.Request) error {
	var in signInRequest
	if err := readJSON(w, r, 32<<10, &in); err != nil {
		return err
	}
	ctx := r.Context()
	refused := func(why error) error {
		s.m.signIns.WithLabelValues("refused").Inc()
		return &apiError{Status: 401, Type: "authentication_error", Message: "Apple's sign-in didn't check out. Try again.", cause: why}
	}
	id, err := s.identity(ctx, in.IdentityToken)
	if errors.Is(err, errAppleDown) {
		s.m.signIns.WithLabelValues("apple_down").Inc()
		return &apiError{Status: 503, Type: "apple_unavailable", Message: "Couldn't reach Apple to check your sign-in. Try again in a minute.", cause: err}
	}
	if err != nil {
		return refused(err)
	}
	// Each sign-in carries a fresh random value, so a token that leaked can't be used again.
	if len(in.Nonce) < 16 || id.Nonce != hex.EncodeToString(hash(in.Nonce)) || id.Subject == "" {
		return refused(errors.New("wrong nonce"))
	}
	t, err := s.db.Exec(ctx, `insert into used_nonces (nonce_hash, expires_at) values ($1, $2) on conflict do nothing`, hash(in.Nonce), id.ExpiresAt.Add(time.Hour))
	if err != nil {
		return err
	}
	if t.RowsAffected() == 0 {
		return refused(errors.New("nonce used before"))
	}
	refresh := ""
	if s.cfg.Apple.SignInKey != nil && in.AuthorizationCode != "" {
		// Only needed when the account is deleted, so a hiccup here doesn't keep anyone out.
		if refresh, err = s.appleRefreshToken(ctx, in.AuthorizationCode); err != nil {
			s.log.Warn("no Apple refresh token", "error", err.Error())
			s.m.signIns.WithLabelValues("no_refresh_token").Inc()
		}
	}
	return s.finishSignIn(w, r, id.Subject, id.Email, refresh, in.Device)
}

// signInForDevelopment lets the simulator in without Apple. LoadConfig refuses it in production.
func (s *Server) signInForDevelopment(w http.ResponseWriter, r *http.Request) error {
	var in struct{ Name, Device string }
	if err := readJSON(w, r, 4<<10, &in); err != nil {
		return err
	}
	if in.Name == "" {
		return fail(400, "invalid_request_error", "Send a name.")
	}
	return s.finishSignIn(w, r, "dev:"+in.Name, in.Name+"@example.com", "", in.Device)
}

func (s *Server) finishSignIn(w http.ResponseWriter, r *http.Request, sub, email, refresh, device string) error {
	ctx := r.Context()
	var uid string
	isNew := false
	token := "nines_" + base64.RawURLEncoding.EncodeToString(randomBytes(32))
	err := pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		// Two first sign-ins at once wait for each other here.
		if _, err := tx.Exec(ctx, `select pg_advisory_xact_lock(hashtextextended($1, 1))`, sub); err != nil {
			return err
		}
		err := tx.QueryRow(ctx, `update users set email = coalesce(nullif($2, ''), email), last_seen_at = now() where apple_sub = $1 returning id`, sub, email).Scan(&uid)
		if errors.Is(err, pgx.ErrNoRows) {
			isNew = true
			if err := tx.QueryRow(ctx, `select gen_random_uuid()`).Scan(&uid); err != nil {
				return err
			}
			_, err = tx.Exec(ctx, `insert into users (id, apple_sub, email, data_key, trial_micros) values ($1, $2, nullif($3, ''), $4,
				coalesce((select micros from spent_trials where sub_hash = $5 and expires_at > now()), 0))`,
				uid, sub, email, s.cfg.wrap(randomBytes(32), "data:"+uid), s.cfg.keyed("trial", sub))
		}
		if err != nil {
			return err
		}
		if refresh != "" {
			if _, err := tx.Exec(ctx, `update users set apple_refresh_token = $2 where id = $1`, uid, s.cfg.wrap([]byte(refresh), "apple:"+uid)); err != nil {
				return err
			}
		}
		if len(device) > 60 {
			device = device[:60]
		}
		_, err = tx.Exec(ctx, `insert into sessions (token_hash, user_id, device, expires_at) values ($1, $2, $3, $4)`, hash(token), uid, []byte(device), s.now().Add(sessionLife))
		return err
	})
	if err != nil {
		return err
	}
	outcome := "returning"
	if isNew {
		outcome = "new"
	}
	s.m.signIns.WithLabelValues(outcome).Inc()
	note(ctx, "user", uid)
	a, err := s.account(ctx, uid)
	if err != nil {
		return err
	}
	return writeJSON(w, 200, signInResponse{token, a})
}

func (s *Server) signOut(w http.ResponseWriter, r *http.Request, u user) error {
	if _, err := s.db.Exec(r.Context(), `delete from sessions where token_hash = $1`, u.token); err != nil {
		return err
	}
	w.WriteHeader(204)
	return nil
}

// MARK: The account

type account struct {
	ID    string `json:"id"`
	Email string `json:"email,omitempty"`
	Plan  plan   `json:"plan"`
	Usage usage  `json:"usage"`
	// Whether they've agreed to the current text about what goes to Anthropic.
	Consented bool `json:"consented"`
	// Whether the app may show the web checkout, on the US storefront only.
	WebCheckout bool `json:"web_checkout"`
	// The newest change this account has. Zero means nothing to restore.
	Rev int64 `json:"rev"`
}

type plan struct {
	Source     string     `json:"source"` // "apple", "stripe" or "trial"
	Product    string     `json:"product,omitempty"`
	ValidUntil *time.Time `json:"valid_until,omitempty"`
	Renews     bool       `json:"renews"`
	sandbox    bool
}

type usage struct {
	// From 0 to 1. Nobody should have to think in tokens.
	Used     float64    `json:"used"`
	ResetsAt *time.Time `json:"resets_at,omitempty"`
}

type rower interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}

func (s *Server) plan(ctx context.Context, db rower, uid string) (plan, error) {
	var p plan
	err := db.QueryRow(ctx, `select provider, product, valid_until, auto_renew, sandbox from subscriptions
		where user_id = $1 and valid_until > now() order by sandbox, valid_until desc limit 1`, uid).Scan(&p.Source, &p.Product, &p.ValidUntil, &p.Renews, &p.sandbox)
	if errors.Is(err, pgx.ErrNoRows) {
		return plan{Source: "trial"}, nil
	}
	return p, err
}

// budget is what Claude may cost for this plan. Apple's test purchases are free, so they get no more than a trial's worth.
func (s *Server) budget(p plan) int64 {
	if p.Source == "trial" || p.sandbox {
		return s.cfg.Claude.TrialMicros
	}
	return s.cfg.Claude.MonthlyMicros
}

func (s *Server) account(ctx context.Context, uid string) (account, error) {
	a := account{ID: uid, WebCheckout: s.cfg.Stripe.on() && s.cfg.Stripe.LinkInApp}
	var consent int
	var trial, month int64
	if err := s.db.QueryRow(ctx, `select coalesce(email, ''), consent_version, rev, trial_micros,
		coalesce((select cost_micros from usage_months where user_id = $1 and month = $2), 0) from users where id = $1`, uid, s.month()).
		Scan(&a.Email, &consent, &a.Rev, &trial, &month); err != nil {
		return a, err
	}
	a.Consented = consent >= consentVersion
	p, err := s.plan(ctx, s.db, uid)
	if err != nil {
		return a, err
	}
	a.Plan = p
	spent := month
	if p.Source == "trial" {
		spent = trial
	} else {
		next := s.month().AddDate(0, 1, 0)
		a.Usage.ResetsAt = &next
	}
	a.Usage.Used = 1
	if b := s.budget(p); b > 0 {
		a.Usage.Used = min(1, float64(spent)/float64(b))
	}
	return a, nil
}

func (s *Server) month() time.Time {
	n := s.now().UTC()
	return time.Date(n.Year(), n.Month(), 1, 0, 0, 0, 0, time.UTC)
}

func (s *Server) getAccount(w http.ResponseWriter, r *http.Request, u user) error {
	a, err := s.account(r.Context(), u.id)
	if err != nil {
		return err
	}
	return writeJSON(w, 200, a)
}

func (s *Server) consent(w http.ResponseWriter, r *http.Request, u user) error {
	if _, err := s.db.Exec(r.Context(), `update users set consent_version = $2, consent_at = now() where id = $1`, u.id, consentVersion); err != nil {
		return err
	}
	return s.getAccount(w, r, u)
}

var errConsent = fail(403, "consent_required", "Your coach needs your OK before anything is shared.")

// export gives everything kept about someone, readable.
func (s *Server) export(w http.ResponseWriter, r *http.Request, u user) error {
	ctx := r.Context()
	a, err := s.account(ctx, u.id)
	if err != nil {
		return err
	}
	key, err := s.dataKey(ctx, u.id)
	if err != nil {
		return err
	}
	rows, err := s.db.Query(ctx, `select kind, key, ord, body, rev from records where user_id = $1 and body is not null order by kind, ord`, u.id)
	if err != nil {
		return err
	}
	recs, _, err := readRecords(rows, key, u.id, 0)
	if err != nil {
		return err
	}
	rows, err = s.db.Query(ctx, `select to_char(month, 'YYYY-MM') as month, requests, input_tokens, output_tokens, searches from usage_months where user_id = $1 order by month`, u.id)
	if err != nil {
		return err
	}
	use, err := pgx.CollectRows(rows, pgx.RowToMap)
	if err != nil {
		return err
	}
	w.Header().Set("content-disposition", `attachment; filename="nines-export.json"`)
	return writeJSON(w, 200, map[string]any{"account": a, "records": recs, "coach_use": use, "exported_at": s.now().UTC()})
}

// MARK: Deleting

type farewell struct {
	AppleRefresh   string `json:"apple_refresh,omitempty"`
	StripeCustomer string `json:"stripe_customer,omitempty"`
}

func (s *Server) deleteAccount(w http.ResponseWriter, r *http.Request, u user) error {
	if err := s.erase(r.Context(), u.id); err != nil {
		return err
	}
	s.log.Info("account deleted", "user", u.id)
	w.WriteHeader(204)
	return nil
}

// erase deletes everything here at once. Telling Apple and Stripe happens in a job that keeps trying,
// so their bad day can't leave someone's data behind, or their card being charged.
func (s *Server) erase(ctx context.Context, uid string) error {
	return pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var sub *string
		var sealed []byte
		var f farewell
		var trial int64
		err := tx.QueryRow(ctx, `select apple_sub, apple_refresh_token, coalesce(stripe_customer_id, ''), trial_micros from users where id = $1 for update`, uid).Scan(&sub, &sealed, &f.StripeCustomer, &trial)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		if len(sealed) > 0 {
			b, err := s.cfg.unwrap(sealed, "apple:"+uid)
			if err != nil {
				return err
			}
			f.AppleRefresh = string(b)
		}
		if f != (farewell{}) {
			if err := s.enqueue(ctx, tx, "farewell", f); err != nil {
				return err
			}
		}
		if sub != nil && trial > 0 {
			if _, err := tx.Exec(ctx, `insert into spent_trials (sub_hash, micros, expires_at) values ($1, $2, now() + interval '1 year')
				on conflict (sub_hash) do update set micros = excluded.micros, expires_at = excluded.expires_at`, s.cfg.keyed("trial", *sub), trial); err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, `delete from users where id = $1`, uid)
		return err
	})
}

func (s *Server) sayFarewell(ctx context.Context, f farewell) error {
	var errs []error
	if f.StripeCustomer != "" {
		errs = append(errs, s.stripeForget(ctx, f.StripeCustomer))
	}
	if f.AppleRefresh != "" {
		errs = append(errs, s.appleRevoke(ctx, f.AppleRefresh))
	}
	return errors.Join(errs...)
}

// appleAccountWebhook hears from Apple when someone stops using their Apple Account here, or deletes it.
func (s *Server) appleAccountWebhook(w http.ResponseWriter, r *http.Request) error {
	var in struct{ Payload string }
	if err := readJSON(w, r, 64<<10, &in); err != nil {
		return err
	}
	id, err := s.identity(r.Context(), in.Payload)
	if err != nil {
		s.m.webhooks.WithLabelValues("apple_account", "refused").Inc()
		if errors.Is(err, errAppleDown) {
			return err
		}
		return &apiError{Status: 401, Type: "authentication_error", Message: "Not from Apple.", cause: err}
	}
	var e struct{ Type, Sub string }
	if err := json.Unmarshal([]byte(id.Events), &e); err != nil {
		return fail(400, "invalid_request_error", "No event.")
	}
	var uid string
	err = s.db.QueryRow(r.Context(), `select id from users where apple_sub = $1`, e.Sub).Scan(&uid)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return err
	}
	if uid != "" {
		switch e.Type {
		case "consent-revoked":
			_, err = s.db.Exec(r.Context(), `delete from sessions where user_id = $1`, uid)
		case "account-delete", "account-deleted":
			err = s.erase(r.Context(), uid)
		default:
			err = nil
		}
		if err != nil {
			return err
		}
	}
	s.m.webhooks.WithLabelValues("apple_account", "ok").Inc()
	w.WriteHeader(200)
	return nil
}
