package nines

import (
	"context"
	"crypto/hmac"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

type Server struct {
	cfg    Config
	db     *pgxpool.Pool
	log    *slog.Logger
	m      *metrics
	keys   *appleKeys
	roots  appleRoots
	claude *http.Client
	out    *http.Client // Apple
	byIP   *limiter     // tries at signing in, and crash reports
	byUser *limiter
	spoken *limiter // lines said out loud
	voiced voicePass
	anyone *limiter // everything else that's open, by address
	openIP *atOnce
	openBy *atOnce // by account
	room   *room
	now    func() time.Time
	life   context.Context // ends when even the last replies have to stop

	passLock sync.Mutex
	pass     string // for sending through Apple
	passMade time.Time
}

func New(cfg Config, db *pgxpool.Pool, log *slog.Logger) *Server {
	t := http.DefaultTransport.(*http.Transport).Clone()
	t.MaxIdleConnsPerHost = 100
	t.ResponseHeaderTimeout = 90 * time.Second
	s := &Server{
		cfg: cfg, db: db, log: log, m: newMetrics(db),
		roots:  appleRootCA(),
		claude: &http.Client{Transport: t},
		out:    &http.Client{Timeout: 15 * time.Second},
		byIP:   newLimiter(30, time.Minute),
		byUser: newLimiter(240, time.Minute),
		spoken: newLimiter(60, time.Minute),
		anyone: newLimiter(300, time.Minute),
		openIP: newAtOnce(10),
		openBy: newAtOnce(16),
		room:   newRoom(),
		now:    time.Now,
		life:   context.Background(),
	}
	s.keys = &appleKeys{url: cfg.Apple.JWKSURL, client: s.out}
	return s
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	open := func(pattern string, h handler) { mux.Handle(pattern, s.wrap(pattern, h)) }
	limited := func(pattern string, h handler) { open(pattern, s.limitIP(s.byIP, h)) }
	public := func(pattern string, h handler) { open(pattern, s.limitIP(s.anyone, h)) }
	signedIn := func(pattern string, h userHandler) { open(pattern, s.signedIn(h)) }

	open("GET /health", func(w http.ResponseWriter, r *http.Request) error { w.WriteHeader(204); return nil })

	limited("POST /v1/auth/apple", s.signInWithApple)
	if s.cfg.DevLogin {
		limited("POST /v1/auth/dev", s.signInForDevelopment)
	}
	signedIn("POST /v1/auth/signout", s.signOut)
	signedIn("GET /v1/account", s.getAccount)
	signedIn("POST /v1/account/consent", s.consent)
	signedIn("GET /v1/account/export", s.export)
	signedIn("DELETE /v1/account", s.deleteAccount)

	signedIn("POST /v1/billing/apple", s.appleTransaction)
	public("POST /webhooks/appstore", s.appStoreWebhook)
	public("POST /webhooks/apple-account", s.appleAccountWebhook)

	signedIn("POST /v1/messages", s.messages)
	signedIn("POST /v1/voice", s.voice)
	signedIn("POST /v1/sync/push", s.push)
	signedIn("GET /v1/sync/pull", s.pull)
	signedIn("DELETE /v1/sync", s.startOver)
	signedIn("POST /v1/coach/start", s.coachStart)
	signedIn("POST /v1/coach/done", s.coachDone)
	signedIn("PUT /v1/nudge", s.nudgePut)
	signedIn("DELETE /v1/nudge", s.nudgeDelete)
	signedIn("PUT /v1/away", s.oldAway)
	signedIn("DELETE /v1/away", s.nudgeDelete)
	limited("POST /v1/crashes", s.crash)
	s.pages(public)
	public("/", func(http.ResponseWriter, *http.Request) error { return fail(404, "not_found", "There's nothing here.") })
	return mux
}

// Metrics is served on its own port, which must not be public.
func (s *Server) Metrics() http.Handler {
	return promhttp.HandlerFor(s.m.reg, promhttp.HandlerOpts{})
}

// MARK: Errors

// apiError is what the app sees. Its shape matches Claude's own errors, so the app reads both the same way.
type apiError struct {
	Status     int
	Type       string
	Message    string
	RetryAfter time.Duration
	cause      error
}

func (e *apiError) Error() string {
	if e.cause != nil {
		return e.Type + ": " + e.cause.Error()
	}
	return e.Type
}
func (e *apiError) Unwrap() error { return e.cause }

func fail(status int, kind, message string) *apiError {
	return &apiError{Status: status, Type: kind, Message: message}
}

func writeJSON(w http.ResponseWriter, status int, v any) error {
	w.Header().Set("content-type", "application/json")
	w.Header().Set("cache-control", "no-store")
	w.WriteHeader(status)
	return json.NewEncoder(w).Encode(v)
}

// parsing lets one request be parsed at a time, since a small one can take a lot of memory while it is.
var parsing sync.Mutex

func readJSON(w http.ResponseWriter, r *http.Request, most int64, into any) error {
	b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, most))
	if err != nil {
		return errBody(err)
	}
	http.NewResponseController(w).SetReadDeadline(time.Time{})
	return parseJSON(b, into)
}

// errBody is what to say when a body didn't arrive.
func errBody(err error) error {
	var big *http.MaxBytesError
	var ours *apiError
	switch {
	case errors.As(err, &big):
		return fail(413, "too_large", "That's too much to send at once.")
	case errors.As(err, &ours):
		return err
	}
	return &apiError{Status: 400, Type: "invalid_request_error", Message: "The request broke off.", cause: err}
}

func parseJSON(b []byte, into any) error {
	if tooManyValues(b) {
		return fail(413, "too_large", "That's too much to send at once.")
	}
	parsing.Lock()
	defer parsing.Unlock()
	if err := json.Unmarshal(b, into); err != nil {
		return &apiError{Status: 400, Type: "invalid_request_error", Message: "The request couldn't be read.", cause: err}
	}
	return nil
}

// MARK: Around every request

type handler func(http.ResponseWriter, *http.Request) error
type user struct {
	id      string
	token   []byte // hash of the session's token
	consent int
	banned  bool
}
type userHandler func(http.ResponseWriter, *http.Request, user) error

const slowest = 128 << 10 // bytes a second

type statusWriter struct {
	http.ResponseWriter
	status int
	bytes  int
}

func (w *statusWriter) WriteHeader(s int) {
	if w.status == 0 {
		w.status = s
	}
	w.ResponseWriter.WriteHeader(s)
}
func (w *statusWriter) Write(b []byte) (int, error) {
	if w.status == 0 {
		w.status = 200
	}
	// Whoever reads too slowly is cut off, since what they're sent takes up room until they have it. This allows a phone with one bar.
	http.NewResponseController(w.ResponseWriter).SetWriteDeadline(time.Now().Add(30*time.Second + time.Duration(len(b))*time.Second/slowest))
	n, err := w.ResponseWriter.Write(b)
	w.bytes += n
	return n, err
}
func (w *statusWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }

type logKey struct{}

// note adds to the request's one log line. Never put health data, messages or tokens here.
func note(ctx context.Context, key string, value any) {
	if l, ok := ctx.Value(logKey{}).(*[]any); ok {
		*l = append(*l, key, value)
	}
}

func (s *Server) wrap(pattern string, h handler) http.Handler {
	_, route, found := strings.Cut(pattern, " ")
	if !found {
		route = "other"
	}
	return http.HandlerFunc(func(raw http.ResponseWriter, r *http.Request) {
		start, w := time.Now(), &statusWriter{ResponseWriter: raw}
		id := fmt.Sprintf("req_%x", randomBytes(10))
		extra := []any{}
		r = r.WithContext(context.WithValue(r.Context(), logKey{}, &extra))
		w.Header().Set("x-request-id", id)
		w.Header().Set("x-content-type-options", "nosniff")
		if s.cfg.Env == "production" {
			w.Header().Set("strict-transport-security", "max-age=31536000")
		}

		err := func() (err error) {
			defer func() {
				if p := recover(); p != nil {
					if p == http.ErrAbortHandler {
						panic(p)
					}
					// Only what kind it was and where. The value itself could hold something that was said.
					if e, ok := p.(runtime.Error); ok {
						p = e.Error()
					} else {
						p = fmt.Sprintf("%T", p)
					}
					err = fmt.Errorf("panic: %v\n%s", p, debug.Stack())
				}
			}()
			if r.ContentLength == 0 {
				http.NewResponseController(raw).SetReadDeadline(time.Time{}) // it's all here
			}
			return h(w, r)
		}()

		level := slog.LevelInfo
		if err != nil {
			var e *apiError
			var pg *pgconn.PgError
			if errors.As(err, &pg) && (pg.Code == "22021" || pg.Code == "22P05") {
				e = &apiError{Status: 400, Type: "invalid_request_error", Message: "Some of that text can't be saved.", cause: err}
			} else if !errors.As(err, &e) {
				e = &apiError{Status: 500, Type: "api_error", Message: "Something broke on our side. Try again in a minute.", cause: err}
			}
			if r.Context().Err() != nil && w.status == 0 {
				e.Status = 499 // they hung up; nobody reads this
			}
			switch {
			case e.Status == 529: // Claude is busy, which passes
				level = slog.LevelWarn
			case e.Status >= 500:
				level = slog.LevelError
			}
			extra = append(extra, "error", err.Error())
			if w.status == 0 {
				if e.RetryAfter > 0 {
					w.Header().Set("retry-after", strconv.Itoa(int(e.RetryAfter.Seconds()+0.99)))
				}
				writeJSON(w, e.Status, map[string]any{"type": "error", "error": map[string]string{"type": e.Type, "message": e.Message}, "request_id": id})
			}
		}
		if w.status == 0 {
			w.status = 200
		}
		took := time.Since(start)
		s.m.requests.WithLabelValues(route, strconv.Itoa(w.status)).Inc()
		if route == "/health" {
			if level == slog.LevelInfo {
				return
			}
		}
		if route != "/v1/messages" {
			s.m.seconds.WithLabelValues(route).Observe(took.Seconds())
		}
		s.log.Log(r.Context(), level, "request", append([]any{"id", id, "route", route, "method", r.Method, "status", w.status, "ms", took.Milliseconds(), "bytes", w.bytes, "app", fmt.Sprintf("%.20s", r.Header.Get("x-nines-app"))}, extra...)...)
	})
}

func (s *Server) ip(r *http.Request) string {
	if s.cfg.IPHeader != "" {
		// Each proxy adds to the end, so only the last one is the host's own word. The rest can be made up.
		all := strings.Split(strings.Join(r.Header.Values(s.cfg.IPHeader), ","), ",")
		return strings.TrimSpace(all[len(all)-1])
	}
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	return host
}

func tooMany(wait time.Duration) error {
	return &apiError{Status: 429, Type: "rate_limit_error", Message: "Too many tries. Give it a minute.", RetryAfter: wait}
}

func (s *Server) limitIP(l *limiter, h handler) handler {
	return func(w http.ResponseWriter, r *http.Request) error {
		from := connection(s.ip(r))
		if wait := l.take(from); wait > 0 {
			return tooMany(wait)
		}
		end := s.openIP.start(from)
		if end == nil {
			return tooMany(5 * time.Second)
		}
		defer end()
		return h(w, r)
	}
}

var errSignedOut = fail(401, "authentication_error", "You're signed out. Sign in again to carry on.")

func (s *Server) signedIn(h userHandler) handler {
	return func(w http.ResponseWriter, r *http.Request) error {
		token, ok := strings.CutPrefix(r.Header.Get("authorization"), "Bearer ")
		if !ok || len(token) < 40 || len(token) > 100 {
			return errSignedOut
		}
		// Looking up a made-up one wakes the database, so each address only gets so many wrong ones.
		from := connection(s.ip(r))
		if wait := s.byIP.look(from); wait > 0 {
			return tooMany(wait)
		}
		u := user{token: s.cfg.keyed("session", token)}
		var used time.Time
		var owner []byte
		err := s.db.QueryRow(r.Context(), `select s.user_id, s.owner, s.last_used_at, u.consent_version, u.banned_at is not null from sessions s join users u on u.id = s.user_id
			where s.token_hash = $1 and s.expires_at > now()`, u.token).Scan(&u.id, &owner, &used, &u.consent, &u.banned)
		if errors.Is(err, pgx.ErrNoRows) {
			s.byIP.take(from)
			return errSignedOut
		}
		if err != nil {
			return err
		}
		if !hmac.Equal(owner, s.cfg.owner(u.token, u.id)) {
			s.log.Error("a sign-in was changed in the database", "user", u.id)
			return errSignedOut
		}
		note(r.Context(), "user", u.id)
		if wait := s.byUser.take(u.id); wait > 0 {
			return &apiError{Status: 429, Type: "rate_limit_error", Message: "Too much at once. Give it a minute.", RetryAfter: wait}
		}
		end := s.openBy.start(u.id)
		if end == nil {
			return &apiError{Status: 429, Type: "rate_limit_error", Message: "Too much at once. Give it a moment.", RetryAfter: 5 * time.Second}
		}
		defer end()
		// A session lasts as long as it's used. Noting that once an hour is enough.
		if s.now().Sub(used) > time.Hour {
			if _, err := s.db.Exec(r.Context(), `with s as (update sessions set last_used_at = now(), expires_at = $2 where token_hash = $1 returning user_id)
				update users set last_seen_at = now() where id = (select user_id from s)`, u.token, s.now().Add(sessionLife)); err != nil {
				return err
			}
		}
		return h(w, r, u)
	}
}
