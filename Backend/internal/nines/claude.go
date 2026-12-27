package nines

import (
	"bufio"
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// The coach runs on the phone. This passes its requests on to Claude with the server's key, inside each
// person's budget, and never writes down what was said.

const (
	mostAtOnce   = 6
	mostTokens   = 32_000
	mostInput    = 300_000 // tokens, estimated. The app starts a fresh thread long before that
	mostRequest  = 32 << 20
	longestReply = 15 * time.Minute
)

// Only what the app uses, so a stolen session can't turn on anything that costs more.
var allowedFields = map[string]bool{
	"model": true, "max_tokens": true, "messages": true, "system": true, "tools": true, "stream": true,
	"thinking": true, "output_config": true, "fallbacks": true, "cache_control": true, "container": true,
}
var allowedBetas = map[string]bool{"server-side-fallback-2026-07-01": true}

// Dollars per million tokens, which is also millionths of a dollar per token.
// https://platform.claude.com/docs/en/about-claude/pricing, checked 2026-12-25.
type price struct{ in, write, hourWrite, read, out float64 }

var prices = map[string]price{
	"claude-opus-5-6":   {4, 5, 8, .20, 20},
	"claude-opus-5-5":   {4, 5, 8, .20, 20},
	"claude-sonnet-5-6": {2, 2.5, 4, .10, 10},
	"claude-sonnet-5-5": {2, 2.5, 4, .10, 10},
}

// Fallbacks run on models this list may not know. Better to count too much than too little.
var unknownPrice = price{5, 6.25, 10, .50, 25}

const searchMicros = 10_000

type tokens struct {
	Type       string `json:"type"`
	Model      string `json:"model"`
	Input      int64  `json:"input_tokens"`
	Output     int64  `json:"output_tokens"`
	CacheRead  int64  `json:"cache_read_input_tokens"`
	CacheWrite int64  `json:"cache_creation_input_tokens"`
	Creation   struct {
		Hour int64 `json:"ephemeral_1h_input_tokens"`
	} `json:"cache_creation"`
	Server struct {
		Searches int64 `json:"web_search_requests"`
	} `json:"server_tool_use"`
	// One entry per attempt, when a request was tried on more than one model.
	Attempts []tokens `json:"iterations"`
}

func (t tokens) micros(model string) int64 {
	p, ok := prices[model]
	if !ok {
		p = unknownPrice
	}
	hour := min(t.Creation.Hour, t.CacheWrite)
	c := float64(t.Input)*p.in + float64(t.CacheWrite-hour)*p.write + float64(hour)*p.hourWrite + float64(t.CacheRead)*p.read + float64(t.Output)*p.out
	each := int64(0)
	for _, a := range t.Attempts {
		m := a.Model
		if m == "" && a.Type != "fallback_message" {
			m = model
		}
		each += a.micros(m)
	}
	return max(int64(c+.5), each) + t.Server.Searches*searchMicros
}

// split is what a reply's cost was made of, for the log.
func (t tokens) split() map[string]int64 {
	return map[string]int64{"input": t.Input, "cache_read": t.CacheRead, "cache_write": t.CacheWrite, "output": t.Output, "searches": t.Server.Searches}
}

// meter reads the usage out of a reply as it goes by.
type meter struct {
	model   string
	t       tokens
	started bool
	done    bool
	refused bool  // stopped by Claude's safety checks
	written int64 // bytes of reply, for when it breaks off before Claude says how much it was
	since   time.Time
}

func (m *meter) read(line []byte) {
	data, ok := bytes.CutPrefix(line, []byte("data:"))
	if !ok {
		return
	}
	switch {
	case bytes.Contains(line[:min(len(line), 80)], []byte("content_block_delta")):
		m.written += int64(len(data)) - 90 // the wrapping around each piece
		return
	case !bytes.Contains(data, []byte(`"message_`)):
		return
	}
	var e struct {
		Type    string `json:"type"`
		Message struct {
			Model string          `json:"model"`
			Usage json.RawMessage `json:"usage"`
		} `json:"message"`
		Delta struct {
			StopReason string `json:"stop_reason"`
		} `json:"delta"`
		Usage json.RawMessage `json:"usage"`
	}
	if json.Unmarshal(data, &e) != nil {
		return
	}
	switch e.Type {
	case "message_start":
		m.started, m.model, m.since = true, e.Message.Model, time.Now()
		m.merge(e.Message.Usage)
	case "message_delta":
		m.refused = e.Delta.StopReason == "refusal"
		m.merge(e.Usage)
	case "message_stop":
		m.done = true
	}
}

// merge takes the newest number for each kind. They're running totals, and a later event may leave some out.
func (m *meter) merge(raw json.RawMessage) {
	if len(raw) > 0 {
		json.Unmarshal(raw, &m.t)
	}
}

func (m *meter) total() tokens {
	if m.started && !m.done {
		// Thinking isn't shown but costs the same, so time counts too: about 100 tokens a second.
		m.t.Output = max(m.t.Output, m.written/3, int64(time.Since(m.since).Seconds()*100))
	}
	return m.t
}

// anthropicID is how Anthropic knows someone. If it reports one, the admin page finds who it is.
func (s *Server) anthropicID(uid string) string {
	return hex.EncodeToString(s.cfg.keyed("anthropic", uid)[:16])
}

// inputTokens guesses high at how much Claude has to read. A document counts for as much as anyone may send,
// because nothing here can tell how many pages are in it. Photos and documents only count as such where Claude looks
// for them, in a message's content. Anywhere else, like in a tool call, the same shape is plain text.
func inputTokens(v any, plain bool) (words, documents int64) {
	switch v := v.(type) {
	case string:
		return int64(len(v))/3 + 1, 0
	case []any:
		for _, x := range v {
			w, d := inputTokens(x, plain)
			words, documents = words+w, documents+d
		}
	case map[string]any:
		media, _ := v["media_type"].(string)
		if (v["type"] == "base64" || v["type"] == "url") && !plain {
			if strings.HasPrefix(media, "image/") {
				return 5000, 0
			}
			return 0, mostInput
		}
		for k, x := range v {
			w, d := inputTokens(x, plain || (k != "content" && k != "source"))
			words, documents = words+w+int64(len(k))/3, documents+d
		}
	default:
		return 1, 0
	}
	return words, documents
}

// prepare checks a request and gets it ready for Claude. It also says what it could cost at most.
func (s *Server) prepare(body []byte, uid string) ([]byte, int64, error) {
	parsing.Lock()
	defer parsing.Unlock()
	bad := func(msg string) error { return fail(400, "invalid_request_error", msg) }
	// The app never sends these, not even an old one.
	tampered := func(msg string) error { return fail(400, "not_allowed", msg) }
	var in map[string]json.RawMessage
	if err := json.Unmarshal(body, &in); err != nil {
		return nil, 0, bad("The request couldn't be read.")
	}
	for k := range in {
		if !allowedFields[k] {
			return nil, 0, tampered(k + " isn't allowed.")
		}
	}
	var model string
	var most int
	var stream bool
	json.Unmarshal(in["model"], &model)
	json.Unmarshal(in["max_tokens"], &most)
	json.Unmarshal(in["stream"], &stream)
	if !slices.Contains(s.cfg.Claude.Models, model) {
		return nil, 0, bad("That model isn't available. Update the app.")
	}
	// With no room for a reply, Claude only loads the conversation. The app does that so a pause between sets doesn't cost a full load.
	loads := string(bytes.TrimSpace(in["max_tokens"])) == "0" && !stream
	if !loads && (most < 1 || most > mostTokens || !stream) {
		return nil, 0, tampered("Replies must be streamed, and at most 32,000 tokens.")
	}
	if f, ok := in["fallbacks"]; ok && string(bytes.TrimSpace(f)) != `"default"` {
		return nil, 0, tampered("Only the default fallbacks are allowed.")
	}
	var tools []struct {
		Type    string `json:"type"`
		MaxUses int    `json:"max_uses"`
	}
	if t, ok := in["tools"]; ok {
		if json.Unmarshal(t, &tools) != nil {
			return nil, 0, bad("The tools couldn't be read.")
		}
	}
	for _, t := range tools {
		search := strings.HasPrefix(t.Type, "web_search_")
		if (t.Type != "" && t.Type != "custom" && !search) || (search && (t.MaxUses < 1 || t.MaxUses > 10)) {
			return nil, 0, tampered("That tool isn't allowed.")
		}
	}
	var words, documents int64
	for _, k := range []string{"system", "tools", "messages"} {
		var v any
		json.Unmarshal(in[k], &v)
		w, d := inputTokens(v, k != "messages")
		words, documents = words+w, documents+d
	}
	if words > mostInput {
		// The app starts a fresh thread when it reads this.
		return nil, 0, bad("prompt is too long for one message.")
	}
	p, ok := prices[model]
	if !ok {
		p = unknownPrice
	}
	// As if nothing was cached and the whole reply was used.
	cost := int64(float64(words+documents)*p.hourWrite + float64(most)*p.out)
	// Lets Anthropic tell one misbehaving person from everyone else, without saying who they are.
	in["metadata"] = json.RawMessage(`{"user_id":"` + s.anthropicID(uid) + `"}`)
	var out bytes.Buffer
	enc := json.NewEncoder(&out)
	enc.SetEscapeHTML(false)
	err := enc.Encode(in)
	return out.Bytes(), cost, err
}

// reserve makes sure there's budget left and sets aside what this reply could cost.
func (s *Server) reserve(ctx context.Context, uid string, most int64) (hold string, trial bool, err error) {
	err = pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var spentTrial int64
		if err := tx.QueryRow(ctx, `select trial_micros from users where id = $1 for update`, uid).Scan(&spentTrial); err != nil {
			return err
		}
		p, err := s.plan(ctx, tx, uid)
		if err != nil {
			return err
		}
		trial = p.Source == "trial"
		spent := spentTrial
		if !trial {
			if err := tx.QueryRow(ctx, `select coalesce(sum(cost_micros), 0)::bigint from usage_months where user_id = $1 and month = $2`, uid, s.month()).Scan(&spent); err != nil {
				return err
			}
		}
		if trial {
			var today int64
			if err := tx.QueryRow(ctx, `select coalesce(sum(micros), 0)::bigint from trial_days where day = $1`, s.today()).Scan(&today); err != nil {
				return err
			}
			if today >= s.cfg.Claude.TrialDayMicros {
				s.log.Error("Free trials are stopped for today: they reached TRIAL_DAILY_USD.", "usd", float64(today)/1e6)
				return fail(403, "trials_full", "A lot of people are trying Nines today. Your trial carries on tomorrow, or pick a plan to keep going now.")
			}
		}
		var held int64
		var open int
		if err := tx.QueryRow(ctx, `select coalesce(sum(micros), 0)::bigint, count(*) from usage_holds where user_id = $1 and expires_at > now()`, uid).Scan(&held, &open); err != nil {
			return err
		}
		if spent >= s.budget(p) {
			if trial {
				return fail(402, "plan_needed", "The free trial on this phone is used up. Pick a plan to keep going.")
			}
			return fail(402, "budget_reached", "Your coach has done all it can this month. It's back on "+s.month().AddDate(0, 1, 0).Format("January 2")+".")
		}
		// The first reply always fits. More at once only while there's room for them.
		if open >= mostAtOnce || (open > 0 && spent+held+most > s.budget(p)) {
			return &apiError{Status: 429, Type: "rate_limit_error", Message: "Your coach is already busy. Try again in a moment.", RetryAfter: 5 * time.Second}
		}
		return tx.QueryRow(ctx, `insert into usage_holds (user_id, micros, expires_at, trial) values ($1, $2, $3, $4) returning id`, uid, most, s.now().Add(longestReply+time.Minute), trial).Scan(&hold)
	})
	return hold, trial, err
}

// settle swaps what was set aside for what it really cost.
func (s *Server) settle(uid, hold string, trial bool, t tokens, model string) (int64, error) {
	cost := t.micros(model)
	save := func(again bool) error {
		// The person may have hung up by now. It still has to be counted.
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		return s.settleOnce(ctx, uid, hold, trial, t, cost, again)
	}
	err := save(false)
	if err != nil {
		// A serverless host can stop the clock once someone hangs up, so the first try may have run out of time in its sleep.
		err = save(true)
	}
	s.count(cost, trial, t)
	return cost, err
}

func (s *Server) count(cost int64, trial bool, t tokens) {
	s.m.claudeCost.Add(float64(cost) / 1e6)
	if trial {
		s.m.trialCost.Add(float64(cost) / 1e6)
	}
	for kind, n := range t.split() {
		s.m.claudeTokens.WithLabelValues(kind).Add(float64(n))
	}
}

func (s *Server) settleOnce(ctx context.Context, uid, hold string, trial bool, t tokens, cost int64, again bool) error {
	return pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		// Whoever deletes their account meanwhile holds this lock too, and counts what was set aside.
		if _, err := tx.Exec(ctx, `select 1 from users where id = $1 for update`, uid); err != nil {
			return err
		}
		gone, err := tx.Exec(ctx, `delete from usage_holds where id = $1`, hold)
		if err != nil {
			return err
		}
		if cost == 0 || (again && gone.RowsAffected() == 0) {
			return nil // nothing to count, or the first try did get through
		}
		var found int
		err = tx.QueryRow(ctx, `update users set trial_micros = trial_micros + $2 where id = $1 returning 1`, uid, map[bool]int64{true: cost}[trial]).Scan(&found)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil // deleted meanwhile, see erase
		}
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `insert into usage_months as m (user_id, month, cost_micros, requests, input_tokens, cache_read_tokens, cache_write_tokens, output_tokens, searches)
			values ($1, $2, $3, 1, $4, $5, $6, $7, $8)
			on conflict (user_id, month) do update set cost_micros = m.cost_micros + excluded.cost_micros, requests = m.requests + 1,
				input_tokens = m.input_tokens + excluded.input_tokens, cache_read_tokens = m.cache_read_tokens + excluded.cache_read_tokens,
				cache_write_tokens = m.cache_write_tokens + excluded.cache_write_tokens, output_tokens = m.output_tokens + excluded.output_tokens, searches = m.searches + excluded.searches`,
			uid, s.month(), trialFree(cost, trial), t.Input, t.CacheRead, t.CacheWrite, t.Output, t.Server.Searches)
		if err != nil {
			return err
		}
		if _, err = tx.Exec(ctx, `insert into usage_days as d (user_id, day, cost_micros, requests) values ($1, $2, $3, 1)
			on conflict (user_id, day) do update set cost_micros = d.cost_micros + excluded.cost_micros, requests = d.requests + 1`, uid, s.today(), cost); err != nil || !trial {
			return err
		}
		return s.addTrialDay(ctx, tx, cost)
	})
}

func (s *Server) addTrialDay(ctx context.Context, tx pgx.Tx, micros int64) error {
	_, err := tx.Exec(ctx, `insert into trial_days as d (day, micros) values ($1, $2) on conflict (day) do update set micros = d.micros + excluded.micros`, s.today(), micros)
	return err
}

// trialFree keeps what the trial used out of the first paid month.
func trialFree(cost int64, trial bool) int64 {
	if trial {
		return 0
	}
	return cost
}

func (s *Server) messages(w http.ResponseWriter, r *http.Request, u user) error {
	if u.banned {
		s.m.turnedAway.WithLabelValues("account_closed").Inc()
		return s.errClosed()
	}
	if u.consent < consentVersion {
		s.m.turnedAway.WithLabelValues("consent").Inc()
		return errConsent
	}
	done, err := s.room.take(u.id, size(r, mostRequest))
	if err != nil {
		s.m.turnedAway.WithLabelValues("no_room").Inc()
		return err
	}
	defer done()
	rc := http.NewResponseController(w)
	rc.SetReadDeadline(time.Now().Add(3 * time.Minute)) // photos over a slow connection
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, mostRequest))
	if err != nil {
		var big *http.MaxBytesError
		if errors.As(err, &big) {
			return fail(413, "request_too_large", "That's too much for one message. Try fewer photos.")
		}
		return &apiError{Status: 400, Type: "invalid_request_error", Message: "The request broke off.", cause: err}
	}
	rc.SetReadDeadline(time.Time{})
	if tooManyValues(body) {
		return fail(400, "invalid_request_error", "The request couldn't be read.")
	}
	body, most, err := s.prepare(body, u.id)
	if err != nil {
		s.m.turnedAway.WithLabelValues("invalid").Inc()
		var e *apiError
		if errors.As(err, &e) && e.Type == "not_allowed" {
			s.signal(u.id, signalTampered)
		}
		return err
	}
	hold, trial, err := s.reserve(r.Context(), u.id, most)
	if err != nil {
		var e *apiError
		if errors.As(err, &e) {
			s.m.turnedAway.WithLabelValues(e.Type).Inc()
		}
		return err
	}
	var m meter
	defer func() {
		t := m.total()
		cost, err := s.settle(u.id, hold, trial, t, m.model)
		note(r.Context(), "cost_micros", cost)
		note(r.Context(), "tokens", t.split())
		if m.refused {
			s.signal(u.id, signalRefused)
		}
		if err != nil {
			// Money spent and not counted. Loud, because it should never happen.
			s.log.Error("usage not saved", "user", u.id, "cost_micros", cost, "error", err.Error())
		}
	}()

	// Hanging up doesn't stop the reply. Claude charges for what it wrote either way, and only says how much at the end.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), longestReply)
	defer cancel()
	defer context.AfterFunc(s.life, cancel)()
	req, err := http.NewRequestWithContext(ctx, "POST", s.cfg.Claude.BaseURL+"/v1/messages", nil)
	if err != nil {
		return err
	}
	sent := &parcel{b: body}
	req.ContentLength, req.GetBody = int64(len(body)), sent.open
	req.Body, _ = sent.open()
	body = nil
	req.Header.Set("content-type", "application/json")
	req.Header.Set("x-api-key", s.cfg.Claude.Key)
	// The app reads the reply, so it says which version it knows.
	if req.Header.Set("anthropic-version", r.Header.Get("anthropic-version")); len(r.Header.Get("anthropic-version")) != 10 {
		return fail(400, "invalid_request_error", "Send anthropic-version.")
	}
	for _, b := range strings.Split(r.Header.Get("anthropic-beta"), ",") {
		if b = strings.TrimSpace(b); allowedBetas[b] {
			req.Header.Add("anthropic-beta", b)
		}
	}
	start := time.Now()
	s.m.inFlight.Inc()
	defer s.m.inFlight.Dec()
	res, err := s.claude.Do(req)
	// Claude has it. The reply can take minutes, and the room is for the next one.
	sent.drop()
	done()
	if err != nil {
		if r.Context().Err() != nil {
			s.m.claude.WithLabelValues("hung_up").Inc()
			return err
		}
		s.m.claude.WithLabelValues("unreachable").Inc()
		return &apiError{Status: 502, Type: "coach_unavailable", Message: "Couldn't reach your coach. Try again in a minute.", cause: err}
	}
	defer res.Body.Close()
	s.m.firstByte.Observe(time.Since(start).Seconds())
	note(r.Context(), "claude_request", res.Header.Get("request-id"))
	note(r.Context(), "claude_workspace", res.Header.Get("anthropic-workspace-id"))
	if res.StatusCode != 200 {
		return s.claudeRefusal(res)
	}

	if strings.HasPrefix(res.Header.Get("content-type"), "application/json") {
		return s.loaded(w, r, res, &m)
	}
	w.Header().Set("content-type", "text/event-stream")
	w.Header().Set("cache-control", "no-store")
	w.Header().Set("x-accel-buffering", "no")
	w.WriteHeader(200)
	rc.Flush()
	lines, gone := bufio.NewReaderSize(res.Body, 64<<10), false
	for {
		line, err := lines.ReadBytes('\n')
		m.read(line)
		if len(line) > 0 && !gone {
			rc.SetWriteDeadline(time.Now().Add(30 * time.Second))
			if _, werr := w.Write(line); werr != nil {
				gone = true
			}
			// A blank line ends an event.
			if len(line) <= 2 {
				rc.Flush()
			}
		}
		if err != nil {
			rc.Flush()
			switch {
			case m.done && !gone:
				s.m.claude.WithLabelValues("ok").Inc()
			case gone || r.Context().Err() != nil:
				s.m.claude.WithLabelValues("hung_up").Inc()
			default:
				s.m.claude.WithLabelValues("broke_off").Inc()
				note(r.Context(), "broke_off", err.Error())
			}
			return nil
		}
	}
}

// loaded answers a request that only keeps a conversation loaded: how much Claude read is all there is to say.
func (s *Server) loaded(w http.ResponseWriter, r *http.Request, res *http.Response, m *meter) error {
	var v struct {
		Model string          `json:"model"`
		Usage json.RawMessage `json:"usage"`
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&v); err != nil {
		s.m.claude.WithLabelValues("broke_off").Inc()
		return &apiError{Status: 502, Type: "coach_unavailable", Message: "Couldn't reach your coach. Try again in a minute.", cause: err}
	}
	m.started, m.done, m.model = true, true, v.Model
	m.merge(v.Usage)
	s.m.claude.WithLabelValues("ok").Inc()
	note(r.Context(), "only_loads", true)
	writeJSON(w, 200, map[string]any{"usage": m.t.split()})
	return nil
}

// claudeRefusal passes on what the app can act on, and hides what's ours to fix.
func (s *Server) claudeRefusal(res *http.Response) error {
	b, _ := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	var e struct {
		Error struct{ Type, Message string }
	}
	json.Unmarshal(b, &e)
	s.m.claude.WithLabelValues(fmt.Sprintf("status_%d", res.StatusCode)).Inc()
	cause := fmt.Errorf("claude said %d %s", res.StatusCode, e.Error.Type)
	switch {
	// Our own spend limit is a 400 and Anthropic's a 429, and trying again at once helps with neither.
	// https://platform.claude.com/docs/en/api/rate-limits, checked 2026-12-25.
	case strings.Contains(e.Error.Message, "API usage limits"):
		s.m.claude.WithLabelValues("spend_limit").Inc()
		s.log.Error("Claude has stopped answering: this month's spend limit is reached. Raise it in the Claude Console.")
		return &apiError{Status: 403, Type: "coach_resting", Message: "Your coach is out of time for this month. It's back by " + s.month().AddDate(0, 1, 0).Format("January 2") + ", maybe sooner. Nothing you wrote is lost.", cause: cause}
	case res.StatusCode == 401, res.StatusCode == 402, res.StatusCode == 403, res.StatusCode == 404, strings.Contains(e.Error.Message, "credit balance"):
		s.m.claude.WithLabelValues("our_account").Inc()
		return &apiError{Status: 503, Type: "coach_unavailable", Message: "Your coach is out for a moment. We're on it.", cause: cause}
	case res.StatusCode == 429, res.StatusCode >= 500:
		return &apiError{Status: 529, Type: "overloaded_error", Message: "Your coach is swamped right now. Try again in a minute.", RetryAfter: 10 * time.Second, cause: cause}
	}
	// The app starts a fresh thread on some of these, so it needs the words.
	return &apiError{Status: res.StatusCode, Type: e.Error.Type, Message: e.Error.Message, cause: cause}
}
