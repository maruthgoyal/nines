package nines

import (
	"cmp"
	"context"
	"embed"
	"errors"
	"fmt"
	"html/template"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// The admin page runs as its own service, never on the public address. It has no login of its own: Google's
// Identity-Aware Proxy, or whatever else stands in front of it, lets people in and says who they are.
// It shows accounts, plans and what coaching costs. What people log or say to their coach isn't here at all.

//go:embed admin/*.html
var adminFiles embed.FS

var adminPages = template.Must(template.New("").Funcs(template.FuncMap{
	"usd":  func(micros int64) string { return fmt.Sprintf("$%.2f", float64(micros)/1e6) },
	"day":  func(t time.Time) string { return t.UTC().Format("Jan 2, 2006") },
	"time": func(t time.Time) string { return t.UTC().Format("Jan 2, 15:04") + " UTC" },
}).ParseFS(adminFiles, "admin/*.html"))

type adminHandler func(w http.ResponseWriter, r *http.Request, who string) error

func (s *Server) Admin() http.Handler {
	mux := http.NewServeMux()
	page := func(pattern string, h adminHandler) { mux.Handle(pattern, s.wrap(pattern, s.adminOnly(h))) }
	page("GET /{$}", s.adminHome)
	page("GET /find", s.adminFind)
	page("GET /person/{id}", s.adminPerson)
	page("POST /person/{id}", s.adminAct)
	page("/", func(http.ResponseWriter, *http.Request, string) error {
		return fail(404, "not_found", "There's nothing here.")
	})
	// Refuses anything another website makes the browser send.
	return http.NewCrossOriginProtection().Handler(mux)
}

func (s *Server) adminOnly(h adminHandler) handler {
	return func(w http.ResponseWriter, r *http.Request) error {
		who := strings.TrimPrefix(r.Header.Get(s.cfg.AdminHeader), "accounts.google.com:")
		var err error
		switch {
		case who != "":
			err = h(w, r, who)
		case s.cfg.Env == "development":
			err = h(w, r, "someone on this computer")
		default:
			// Without a login in front, nobody gets in.
			err = fail(403, "no_login", "Turn on the login in front of this page first. See docs/PRODUCTION.md.")
		}
		if e := (*apiError)(nil); errors.As(err, &e) && e.Status < 500 {
			if show := s.show(w, e.Status, "message", e.Message); show != nil {
				return show
			}
		}
		return err
	}
}

func (s *Server) show(w http.ResponseWriter, status int, page string, data any) error {
	var b strings.Builder
	if err := adminPages.ExecuteTemplate(&b, page, data); err != nil {
		return err
	}
	h := w.Header()
	h.Set("content-type", "text/html; charset=utf-8")
	h.Set("cache-control", "no-store")
	h.Set("content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
	h.Set("referrer-policy", "same-origin")
	w.WriteHeader(status)
	_, err := w.Write([]byte(b.String()))
	return err
}

// MARK: The first page

type numbers struct {
	People, New, Subscribers, Banned, Refunds, Crashes int64
	Today, Month, TrialToday                           int64 // millionths of a dollar
	TrialDay                                           int64
}

type personRow struct {
	ID     string
	Email  string
	Banned bool
	Cost   int64
}

type suspect struct {
	ID, Email string
	Why       []reason
}

type adminNote struct {
	At     time.Time
	Who    string
	Action string
	User   string
	Note   string
}

func (s *Server) adminHome(w http.ResponseWriter, r *http.Request, _ string) error {
	ctx := r.Context()
	n := numbers{TrialDay: s.cfg.Claude.TrialDayMicros}
	if err := s.db.QueryRow(ctx, `select (select count(*) from users), (select count(*) from users where created_at > now() - interval '7 days'),
		(select count(distinct user_id) from subscriptions where valid_until > now() and not sandbox), (select count(*) from users where banned_at is not null),
		(select coalesce(sum(n), 0) from signals where kind = 'refund' and day > $1::date - 30),
		(select count(*) from crash_reports where created_at > now() - interval '1 day'),
		(select coalesce(sum(cost_micros), 0)::bigint from usage_days where day = $1),
		(select coalesce(sum(cost_micros), 0)::bigint from usage_days where day >= $2),
		(select coalesce(sum(micros), 0)::bigint from trial_days where day = $1)`, s.today(), s.month()).
		Scan(&n.People, &n.New, &n.Subscribers, &n.Banned, &n.Refunds, &n.Crashes, &n.Today, &n.Month, &n.TrialToday); err != nil {
		return err
	}
	all, err := s.suspects(ctx)
	if err != nil {
		return err
	}
	var look []suspect
	for _, x := range all {
		if len(look) == 0 || look[len(look)-1].ID != x.UserID {
			look = append(look, suspect{ID: x.UserID, Email: x.Email})
		}
		look[len(look)-1].Why = append(look[len(look)-1].Why, x)
	}
	s.m.suspects.Set(float64(len(look)))
	rows, err := s.db.Query(ctx, `select u.id, coalesce(u.email, ''), u.banned_at is not null, sum(d.cost_micros)::bigint from usage_days d join users u on u.id = d.user_id
		where d.day >= $1 group by u.id order by 4 desc limit 10`, s.month())
	if err != nil {
		return err
	}
	top, err := pgx.CollectRows(rows, pgx.RowToStructByPos[personRow])
	if err != nil {
		return err
	}
	if rows, err = s.db.Query(ctx, `select id, coalesce(email, ''), banned_at is not null, 0::bigint from users order by created_at desc limit 10`); err != nil {
		return err
	}
	newest, err := pgx.CollectRows(rows, pgx.RowToStructByPos[personRow])
	if err != nil {
		return err
	}
	log, err := s.adminNotes(ctx, `order by id desc limit 10`)
	if err != nil {
		return err
	}
	return s.show(w, 200, "home", map[string]any{"N": n, "Look": look, "Top": top, "Newest": newest, "Log": log})
}

func (s *Server) adminNotes(ctx context.Context, which string, args ...any) ([]adminNote, error) {
	rows, err := s.db.Query(ctx, `select at, who, action, coalesce(user_id::text, ''), note from admin_log `+which, args...)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowToStructByPos[adminNote])
}

// MARK: Finding someone

var (
	uuidShape = regexp.MustCompile(`^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$`)
	hexShape  = regexp.MustCompile(`^[0-9a-f]{32}$`)
)

// adminFind takes an email address, an account ID, Apple's ID for a subscription, or the ID Anthropic has for someone.
func (s *Server) adminFind(w http.ResponseWriter, r *http.Request, _ string) error {
	ctx, q := r.Context(), strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q")))
	where, arg := `u.id = (select user_id from subscriptions where id = $1)`, q
	switch {
	case q == "":
		http.Redirect(w, r, "/", http.StatusSeeOther)
		return nil
	case uuidShape.MatchString(q):
		where = `u.id = $1::uuid`
	case hexShape.MatchString(q):
		where = `u.anthropic_id = $1`
	case strings.Contains(q, "@"):
		where = `lower(u.email) = $1`
	}
	rows, err := s.db.Query(ctx, `select u.id, coalesce(u.email, ''), u.banned_at is not null, 0::bigint from users u where `+where+` limit 50`, arg)
	if err != nil {
		return err
	}
	found, err := pgx.CollectRows(rows, pgx.RowToStructByPos[personRow])
	if err != nil {
		return err
	}
	switch len(found) {
	case 0:
		return fail(404, "not_found", "Nobody has that email address or ID.")
	case 1:
		http.Redirect(w, r, "/person/"+found[0].ID, http.StatusSeeOther)
		return nil
	}
	return s.show(w, 200, "found", found)
}

// MARK: One person

type adminPlan struct {
	ID, Product, Status string
	Until               time.Time
	Renews, Sandbox     bool
}

type adminPhone struct {
	Device        string
	Since, LastOn time.Time
}

type adminDay struct {
	Day      time.Time
	Cost     int64
	Requests int64
}

type adminPersonPage struct {
	account
	Joined, LastSeen time.Time
	BannedAt         *time.Time
	BanReason        string
	ReviewedAt       *time.Time
	Trial            int64
	AnthropicID      string
	Limit            int64 // what Claude may cost them in a month
	SameNetwork      []personRow
	Why              []reason
	Signals          []reason
	Plans            []adminPlan
	Phones           []adminPhone
	Days             []adminDay
	Log              []adminNote
}

// UsedPercent is how much of what the plan allows is gone.
func (p adminPersonPage) UsedPercent() float64 { return p.Usage.Used * 100 }

func (s *Server) adminPerson(w http.ResponseWriter, r *http.Request, _ string) error {
	ctx, id := r.Context(), r.PathValue("id")
	nobody := fail(404, "not_found", "This account doesn't exist, or it was deleted.")
	if !uuidShape.MatchString(id) {
		return nobody
	}
	var p adminPersonPage
	err := s.db.QueryRow(ctx, `select created_at, last_seen_at, banned_at, coalesce(ban_reason, ''), reviewed_at, trial_micros, coalesce(anthropic_id, '') from users where id = $1`, id).
		Scan(&p.Joined, &p.LastSeen, &p.BannedAt, &p.BanReason, &p.ReviewedAt, &p.Trial, &p.AnthropicID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nobody
	}
	if err != nil {
		return err
	}
	if p.account, err = s.account(ctx, id); err != nil {
		return err
	}
	if p.Limit = p.Plan.limit; p.Limit == 0 {
		p.Limit = s.cfg.Claude.MonthlyMicros
	}
	all, err := s.suspects(ctx)
	if err != nil {
		return err
	}
	for _, x := range all {
		if x.UserID == id {
			p.Why = append(p.Why, x)
		}
	}
	for _, q := range []struct {
		sql  string
		read func(pgx.Rows) error
	}{
		{`select user_id, '', kind, sum(n)::bigint from signals where user_id = $1 group by user_id, kind order by kind`, collect(&p.Signals)},
		{`select id, product, status, valid_until, auto_renew, sandbox from subscriptions where user_id = $1 order by valid_until desc limit 20`, collect(&p.Plans)},
		{`select device, created_at, last_used_at from sessions where user_id = $1 and expires_at > now() order by last_used_at desc limit 20`, collect(&p.Phones)},
		{`select day, cost_micros, requests from usage_days where user_id = $1 order by day desc limit 14`, collect(&p.Days)},
		{`select o.id, coalesce(o.email, ''), o.banned_at is not null, 0::bigint from users o join users u on u.network = o.network where u.id = $1 and o.id <> u.id order by o.created_at desc limit 20`, collect(&p.SameNetwork)},
	} {
		rows, err := s.db.Query(ctx, q.sql, id)
		if err != nil {
			return err
		}
		if err := q.read(rows); err != nil {
			return err
		}
	}
	if p.Log, err = s.adminNotes(ctx, `where user_id = $1 order by id desc limit 20`, id); err != nil {
		return err
	}
	return s.show(w, 200, "person", p)
}

func collect[T any](into *[]T) func(pgx.Rows) error {
	return func(rows pgx.Rows) (err error) {
		*into, err = pgx.CollectRows(rows, pgx.RowToStructByPos[T])
		return err
	}
}

// adminAct closes an account, opens it again, gives it a plan for nothing or another limit, signs its phones out, or marks it as fine.
func (s *Server) adminAct(w http.ResponseWriter, r *http.Request, who string) error {
	ctx, id := r.Context(), r.PathValue("id")
	r.Body = http.MaxBytesReader(w, r.Body, 16<<10)
	if err := r.ParseForm(); err != nil || !uuidShape.MatchString(id) {
		return fail(400, "invalid_request_error", "That didn't come through. Go back and try again.")
	}
	action, why := r.PostForm.Get("do"), strings.TrimSpace(r.PostForm.Get("why"))
	if len(why) > 1000 {
		return fail(400, "invalid_request_error", "Keep the reason shorter.")
	}
	var sql string
	args := []any{id}
	switch action {
	case "ban":
		if why == "" {
			return fail(400, "invalid_request_error", "Say why, so it still makes sense later.")
		}
		sql, args = `update users set banned_at = coalesce(banned_at, now()), ban_reason = $2 where id = $1`, append(args, why)
	case "unban":
		// Also counts as looked at, or the same reasons would bring it straight back.
		sql = `update users set banned_at = null, ban_reason = null, reviewed_at = now() where id = $1`
	case "fine":
		sql = `update users set reviewed_at = now() where id = $1`
	case "free":
		sql = `update users set free_until = now() + interval '1 year' where id = $1`
	case "unfree":
		sql = `update users set free_until = null where id = $1`
	case "limit":
		// In whole dollars. Empty goes back to the usual.
		usd, err := strconv.Atoi(cmp.Or(why, "0"))
		if err != nil || usd < 0 || usd > 1000 || (why != "" && usd == 0) {
			return fail(400, "invalid_request_error", "Type a whole number of dollars from 1 to 1000, or leave it empty for the usual limit.")
		}
		sql, args = `update users set monthly_micros = nullif($2::bigint, 0) where id = $1`, append(args, int64(usd)*1e6)
	case "signout":
		sql = `with gone as (delete from sessions where user_id = $1), quiet as (delete from nudges where user_id = $1) select 1 from users where id = $1`
	default:
		return fail(400, "invalid_request_error", "There's no such button.")
	}
	err := pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		t, err := tx.Exec(ctx, sql, args...)
		if err != nil {
			return err
		}
		if t.RowsAffected() == 0 {
			return fail(404, "not_found", "This account doesn't exist, or it was deleted.")
		}
		_, err = tx.Exec(ctx, `insert into admin_log (who, action, user_id, note) values ($1, $2, $3, $4)`, who, action, id, why)
		return err
	})
	if err != nil {
		return err
	}
	note(ctx, "user", id)
	note(ctx, "admin_action", action)
	http.Redirect(w, r, "/person/"+url.PathEscape(id), http.StatusSeeOther)
	return nil
}
