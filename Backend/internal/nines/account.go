package nines

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// MARK: Signing in

type signInRequest struct {
	IdentityToken     string `json:"identity_token"`
	AuthorizationCode string `json:"authorization_code"`
	Nonce             string `json:"nonce"`
	Device            string `json:"device"`
	// From Apple's DeviceCheck, good for asking about this phone for a short while.
	Phone string `json:"phone"`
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
	hadTrial, markPhone := false, false
	if s.cfg.Apple.OneTrialPerPhone {
		var known bool
		if err := s.db.QueryRow(ctx, `select exists (select 1 from users where apple_sub = $1)`, id.Subject).Scan(&known); err != nil {
			return err
		}
		if !known {
			switch hadTrial, err = s.phoneHadTrial(ctx, in.Phone); {
			case errors.Is(err, errBadPhone):
				s.m.signIns.WithLabelValues("no_phone_check").Inc()
				return &apiError{Status: 400, Type: "phone_unchecked", Message: "Couldn't check this phone with Apple. Try again in a minute.", cause: err}
			case err != nil:
				// Apple's or our own trouble shouldn't keep anyone out. It costs one trial at most.
				s.log.Error("couldn't ask Apple about a phone, so it gets a trial", "error", err.Error())
			default:
				markPhone = !hadTrial
			}
		}
	}
	refresh := ""
	if s.cfg.Apple.SignInKey != nil && in.AuthorizationCode != "" {
		// Only needed when the account is deleted, so a hiccup here doesn't keep anyone out.
		if refresh, err = s.appleRefreshToken(ctx, in.AuthorizationCode); err != nil {
			s.log.Warn("no Apple refresh token", "error", err.Error())
			s.m.signIns.WithLabelValues("no_refresh_token").Inc()
		}
	}
	if markPhone {
		// Before the account exists: a serverless host may stop the clock once the answer is out.
		if err := s.markPhone(ctx, in.Phone); err != nil {
			s.log.Warn("couldn't mark a phone as having had its trial", "error", err.Error())
		}
	}
	return s.finishSignIn(w, r, id.Subject, id.Email, refresh, in.Device, hadTrial)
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
	return s.finishSignIn(w, r, "dev:"+in.Name, in.Name+"@example.com", "", in.Device, false)
}

func (s *Server) finishSignIn(w http.ResponseWriter, r *http.Request, sub, email, refresh, device string, hadTrial bool) error {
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
			// What an earlier account here used this month.
			var month *time.Time
			var used int64
			if err := tx.QueryRow(ctx, `select month, month_micros from spent_trials where sub_hash = $1`, s.cfg.keyed("trial", sub)).Scan(&month, &used); err != nil && !errors.Is(err, pgx.ErrNoRows) {
				return err
			}
			_, err = tx.Exec(ctx, `with was as (delete from spent_trials where sub_hash = $5 returning micros, banned_at, expires_at), before as (select * from was where expires_at > now())
				insert into users (id, apple_sub, email, data_key, network, anthropic_id, trial_micros, banned_at, ban_reason) values ($1, $2, nullif($3, ''), $4, $6, $8,
				coalesce((select micros from before), $7), (select banned_at from before), (select 'Closed earlier, then deleted and made again' from before where banned_at is not null))`,
				uid, sub, email, s.cfg.wrap(randomBytes(32), aboutKey(uid, sub)), s.cfg.keyed("trial", sub), s.network(s.ip(r)), map[bool]int64{true: s.cfg.Claude.TrialMicros}[hadTrial], s.anthropicID(uid))
			if err == nil && month != nil && used > 0 {
				_, err = tx.Exec(ctx, `insert into usage_months (user_id, month, cost_micros) values ($1, $2, $3)`, uid, month, used)
			}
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
		h := s.cfg.keyed("session", token)
		_, err = tx.Exec(ctx, `insert into sessions (token_hash, user_id, device, expires_at, owner) values ($1, $2, $3, $4, $5)`, h, uid, []byte(strings.ToValidUTF8(device, "")), s.now().Add(sessionLife), s.cfg.owner(h, uid))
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

// signOut also stops the texts: a phone that's signed out shouldn't get any. Another phone of theirs starts them again when it's opened.
func (s *Server) signOut(w http.ResponseWriter, r *http.Request, u user) error {
	if _, err := s.db.Exec(r.Context(), `with quiet as (delete from away where user_id = $2) delete from sessions where token_hash = $1`, u.token, u.id); err != nil {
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
	// The newest change this account has. Zero means nothing to restore.
	Rev int64 `json:"rev"`
	// The fingerprint of the key their backup is locked with. The key stays on their phones.
	Lock string `json:"lock,omitempty"`
	// Whether the app should talk to Claude by itself.
	Direct bool `json:"direct,omitempty"`
}

type plan struct {
	Source     string     `json:"source"` // "apple", "free" or "trial"
	Product    string     `json:"product,omitempty"`
	ValidUntil *time.Time `json:"valid_until,omitempty"`
	Renews     bool       `json:"renews"`
	sandbox    bool
	// A test purchase while friends are trying the app before launch.
	friend bool
	// What Claude may cost them in a month, when it isn't the usual.
	limit int64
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
	friends := s.cfg.FriendsUntil
	err := db.QueryRow(ctx, `select 'apple', product, valid_until, auto_renew, sandbox from subscriptions
		where user_id = $1 and (valid_until > now() or (sandbox and status <> 'refunded' and $2)) order by sandbox, valid_until desc limit 1`,
		uid, s.now().Before(friends)).Scan(&p.Source, &p.Product, &p.ValidUntil, &p.Renews, &p.sandbox)
	none := errors.Is(err, pgx.ErrNoRows)
	if err != nil && !none {
		return p, err
	}
	var free *time.Time
	if err := db.QueryRow(ctx, `select free_until, coalesce(monthly_micros, 0) from users where id = $1`, uid).Scan(&free, &p.limit); err != nil {
		return p, err
	}
	// Someone who was given a plan has all of it, also while trying out Apple's test purchases.
	if (none || p.sandbox) && free != nil && s.now().Before(*free) {
		return plan{Source: "free", ValidUntil: free, limit: p.limit}, nil
	}
	if none && s.now().Before(friends) {
		// Before launch only people on TestFlight can sign in.
		return plan{Source: "free", ValidUntil: &friends, limit: p.limit}, nil
	}
	if none {
		return plan{Source: "trial"}, nil
	}
	if p.sandbox && s.now().Before(friends) {
		// TestFlight ends every test plan after a week, whatever its length.
		p.friend, p.Renews, p.ValidUntil = true, false, &friends
	}
	return p, nil
}

// budget is what Claude may cost for this plan. Apple's test purchases are free, so they get no more than a trial's worth,
// except while friends are trying the app.
func (s *Server) budget(p plan) int64 {
	if p.Source == "trial" || (p.sandbox && !p.friend) {
		return s.cfg.Claude.TrialMicros
	}
	if p.limit > 0 {
		return p.limit
	}
	return s.cfg.Claude.MonthlyMicros
}

func (s *Server) account(ctx context.Context, uid string) (account, error) {
	a := account{ID: uid, Direct: s.cfg.Claude.Direct}
	var consent int
	var trial, month int64
	if err := s.db.QueryRow(ctx, `select coalesce(email, ''), consent_version, rev, coalesce(lock_id, ''), trial_micros,
		coalesce((select cost_micros from usage_months where user_id = $1 and month = $2), 0) from users where id = $1`, uid, s.month()).
		Scan(&a.Email, &consent, &a.Rev, &a.Lock, &trial, &month); err != nil {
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
	done, err := s.room.take(u.id, mostRoomEach)
	if err != nil {
		return err
	}
	defer done()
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
	AppleRefresh string `json:"apple_refresh"`
}

func (s *Server) deleteAccount(w http.ResponseWriter, r *http.Request, u user) error {
	if err := s.erase(r.Context(), u.id); err != nil {
		return err
	}
	s.log.Info("account deleted", "user", u.id)
	w.WriteHeader(204)
	return nil
}

// erase deletes everything here at once. Telling Apple happens in a job that keeps trying,
// so its bad day can't leave someone's data behind.
func (s *Server) erase(ctx context.Context, uid string) error {
	err := pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var sub *string
		var sealed []byte
		var trial int64
		var banned *time.Time
		err := tx.QueryRow(ctx, `select apple_sub, apple_refresh_token, trial_micros, banned_at from users where id = $1 for update`, uid).Scan(&sub, &sealed, &trial, &banned)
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
			if err := s.enqueue(ctx, tx, "farewell", farewell{string(b)}); err != nil {
				return err
			}
		}
		// Replies still being written count in full, because by the time they end there's nobody left to count them for.
		var held, month int64
		if err := tx.QueryRow(ctx, `select (select coalesce(sum(micros), 0) from usage_holds where user_id = $1 and expires_at > now())::bigint,
			(select coalesce(sum(cost_micros), 0) from usage_months where user_id = $1 and month = $2)::bigint`, uid, s.month()).Scan(&held, &month); err != nil {
			return err
		}
		p, err := s.plan(ctx, tx, uid)
		if err != nil {
			return err
		}
		if p.Source == "trial" {
			trial += held
			if err := s.addTrialDay(ctx, tx, held); err != nil {
				return err
			}
		} else {
			month += held
		}
		// Also when they used none of it, or the mark on their phone would take away a trial they never had.
		if sub != nil {
			if _, err := tx.Exec(ctx, `insert into spent_trials (sub_hash, micros, banned_at, month, month_micros, expires_at) values ($1, $2, $3, $4, $5, now() + interval '1 year')
				on conflict (sub_hash) do update set micros = excluded.micros, banned_at = excluded.banned_at,
					month = excluded.month, month_micros = excluded.month_micros, expires_at = excluded.expires_at`, s.cfg.keyed("trial", *sub), trial, banned, s.month(), month); err != nil {
				return err
			}
		}
		if _, err := tx.Exec(ctx, `update admin_log set user_id = null, note = '' where user_id = $1`, uid); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `delete from users where id = $1`, uid)
		return err
	})
	if err == nil {
		s.runJobsNow(ctx)
	}
	return err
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
