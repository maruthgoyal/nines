package nines

import (
	"context"
	"errors"
	"net/http"
	"regexp"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// With COACH_DIRECT the app talks to Claude by itself, so what's said never comes here. It asks before each reply whether there's budget left,
// and says afterwards how many tokens it took. Anthropic lets in only the real app, on a real phone.

type coachStart struct {
	Model string `json:"model"`
	// The app's guess at how much Claude has to read, and the most it may write.
	Input     int64 `json:"input_tokens"`
	MaxTokens int64 `json:"max_tokens"`
}

type coachStarted struct {
	ID string `json:"id"`
	// How Anthropic knows this person. If it reports someone, the admin page finds who it is.
	User string `json:"user"`
}

var troubleShape = regexp.MustCompile(`^[a-z]{1,20} -?\d{1,5}( req_[A-Za-z0-9]{1,40})?( wrkspc_[A-Za-z0-9]{1,40})?`)

type coachDone struct {
	ID    string `json:"id"`
	Model string `json:"model"`
	Usage tokens `json:"usage"`
	// "refusal" when Claude's safety checks stopped it, "spend_limit" or "our_account" when Claude turned us away.
	Trouble string `json:"trouble,omitempty"`
	// Where it was turned away, like "register 403".
	Why string `json:"why,omitempty"`
}

func (s *Server) coachStart(w http.ResponseWriter, r *http.Request, u user) error {
	turnedAway := func(why string, err error) error { s.m.turnedAway.WithLabelValues(why).Inc(); return err }
	if u.banned {
		return turnedAway("account_closed", s.errClosed())
	}
	if u.consent < consentVersion {
		return turnedAway("consent", errConsent)
	}
	var in coachStart
	if err := readJSON(w, r, 4<<10, &in); err != nil {
		return err
	}
	if !slices.Contains(s.cfg.Claude.Models, in.Model) {
		return turnedAway("invalid", fail(400, "invalid_request_error", "That model isn't available. Update the app."))
	}
	if in.Input < 0 || in.Input > 1_000_000 || in.MaxTokens < 1 || in.MaxTokens > mostTokens {
		return turnedAway("invalid", fail(400, "invalid_request_error", "That's too much for one message."))
	}
	p, ok := prices[in.Model]
	if !ok {
		p = unknownPrice
	}
	hold, _, err := s.reserve(r.Context(), u.id, int64(float64(in.Input)*p.hourWrite+float64(in.MaxTokens)*p.out))
	if err != nil {
		var e *apiError
		if errors.As(err, &e) {
			return turnedAway(e.Type, err)
		}
		return err
	}
	return writeJSON(w, 200, coachStarted{hold, s.anthropicID(u.id)})
}

// coachDone counts a reply once, however often the phone says so. It may be days late, if the phone was offline.
func (s *Server) coachDone(w http.ResponseWriter, r *http.Request, u user) error {
	var in coachDone
	if err := readJSON(w, r, 64<<10, &in); err != nil {
		return err
	}
	if in.Usage.negative() || len(in.ID) != 36 {
		return fail(400, "invalid_request_error", "That couldn't be read.")
	}
	switch in.Trouble {
	case "refusal":
		s.signal(u.id, signalRefused)
	case "spend_limit":
		s.m.claude.WithLabelValues("spend_limit").Inc()
		s.log.Error("Claude has stopped answering: this month's spend limit is reached. Raise it in the Claude Console.")
	case "probe":
		s.log.Info("Claude turned down the newest model, straight from a phone", "model", in.Model, "why", troubleShape.FindString(in.Why))
	case "our_account":
		s.m.claude.WithLabelValues("our_account").Inc()
		s.log.Error("Claude turns the app away. Check the app integration and the account in the Claude Console.", "why", troubleShape.FindString(in.Why))
	}
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 10*time.Second)
	defer cancel()
	var trial bool
	err := s.db.QueryRow(ctx, `select trial from usage_holds where id::text = $1 and user_id = $2`, in.ID, u.id).Scan(&trial)
	if errors.Is(err, pgx.ErrNoRows) {
		w.WriteHeader(204) // counted before
		return nil
	}
	if err != nil {
		return err
	}
	cost := in.Usage.micros(in.Model)
	if err := s.settleOnce(ctx, u.id, in.ID, trial, in.Usage, cost, true); err != nil {
		return err
	}
	s.count(cost, trial, in.Usage)
	note(r.Context(), "cost_micros", cost)
	note(r.Context(), "tokens", in.Usage.split())
	w.WriteHeader(204)
	return nil
}

// negative finds numbers that would give budget back.
func (t tokens) negative() bool {
	if min(t.Input, t.Output, t.CacheRead, t.CacheWrite, t.Creation.Hour, t.Server.Searches) < 0 || max(t.Input, t.Output, t.CacheRead, t.CacheWrite, t.Server.Searches) > 100_000_000 {
		return true
	}
	return slices.ContainsFunc(t.Attempts, tokens.negative)
}
