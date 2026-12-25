package nines

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"regexp"
	"strings"
	"sync"
	"time"
	_ "time/tzdata" // the container has no time zones of its own

	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"
)

// The coach while the app is closed. It keeps the last thing the phone sent, looks at it now and then, and texts first
// when there's a reason to. It changes nothing: the plan and the log live on the phone.
//
// `nines look` does everyone who's due and stops. A scheduler runs it every 30 minutes.

const (
	firstHour, lastHour = 7, 22 // on their clock
	textsADay           = 3
	betweenTexts        = 90 * time.Minute
	betweenLooks        = 45 * time.Minute
	afterUse            = 20 * time.Minute
	giveUpAfter         = 14 * 24 * time.Hour
	mostLetter          = 1 << 20
	looksAtOnce         = 8
)

// letter is what the phone sends. The words are the app's, so a new version of the app needs no new server.
type letter struct {
	Used    time.Time    `json:"used"` // when they last had the app open
	Zone    string       `json:"zone"`
	Wanted  bool         `json:"wanted"` // they want the coach to text first, and notifications are on
	Model   string       `json:"model"`
	Effort  string       `json:"effort"`
	Version string       `json:"version"`
	Betas   string       `json:"betas,omitempty"`
	System  string       `json:"system"`
	Context string       `json:"context"` // how things stand, in words
	Busy    bool         `json:"busy"`    // in the middle of a workout or cooking
	Push    *pushAddress `json:"push,omitempty"`
	Have    []string     `json:"have,omitempty"` // texts from here that are in the chat already
}

type pushAddress struct {
	Token string `json:"token"`
	// Copies installed from Xcode use Apple's test service.
	Sandbox bool   `json:"sandbox"`
	Sound   string `json:"sound,omitempty"`
}

type awayText struct {
	ID   string    `json:"id"`
	At   time.Time `json:"at"`
	Text string    `json:"text"`
	Note string    `json:"note,omitempty"` // for the coach in the app, not for the person
}

type awayBook struct {
	Waiting []awayText `json:"waiting,omitempty"` // not in the app's chat yet
	Sent    []awayText `json:"sent,omitempty"`    // lately, so it doesn't repeat itself
}

var pushTokenShape = regexp.MustCompile(`^[0-9a-fA-F]{32,200}$`)

func (s *Server) canText() bool { return s.cfg.Apple.PushKey != nil && s.cfg.Apple.PushKeyID != "" }

func (s *Server) sealAway(key []byte, uid, what string, v any) ([]byte, error) {
	b, err := json.Marshal(v)
	return seal(key, b, "away:"+what+":"+uid), err
}

func openAway(key, box []byte, uid, what string, into any) error {
	if len(box) == 0 {
		return nil
	}
	b, err := open(key, box, "away:"+what+":"+uid)
	if err != nil {
		return err
	}
	return json.Unmarshal(b, into)
}

// MARK: The phone

func (s *Server) awayPut(w http.ResponseWriter, r *http.Request, u user) error {
	if u.banned {
		return s.errClosed()
	}
	if u.consent < consentVersion {
		return errConsent
	}
	done, err := s.room.take(u.id, size(r, mostLetter))
	if err != nil {
		return err
	}
	defer done()
	var l letter
	if err := readJSON(w, r, mostLetter, &l); err != nil {
		return err
	}
	zone, zerr := time.LoadLocation(l.Zone)
	if zerr != nil || l.Zone == "" || len(l.Version) != 10 || len(l.Have) > 100 || (l.Push != nil && (!pushTokenShape.MatchString(l.Push.Token) || len(l.Push.Sound) > 100)) {
		return fail(400, "invalid_request_error", "That couldn't be read.")
	}
	ctx, now := r.Context(), s.now()
	// The phone may be a moment ahead of this clock.
	if l.Used.After(now) {
		l.Used = now
	}
	key, err := s.dataKey(ctx, u.id)
	if err != nil {
		return err
	}
	have := map[string]bool{}
	for _, id := range l.Have {
		have[id] = true
	}
	l.Have = nil
	sealed, err := s.sealAway(key, u.id, "letter", l)
	if err != nil {
		return err
	}
	book := awayBook{}
	err = pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var box []byte
		var next *time.Time
		err := tx.QueryRow(ctx, `select book, next_at from away where user_id = $1 for update`, u.id).Scan(&box, &next)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		if err := openAway(key, box, u.id, "book", &book); err != nil {
			return err
		}
		var left []awayText
		for _, t := range book.Waiting {
			if !have[t.ID] {
				left = append(left, t)
			}
		}
		book.Waiting = left
		if box, err = s.sealAway(key, u.id, "book", book); err != nil {
			return err
		}
		switch {
		case !s.canText() || !l.Wanted || l.Push == nil:
			next = nil
		case next == nil:
			t := inHours(now.Add(3*time.Hour), zone)
			next = &t
		}
		_, err = tx.Exec(ctx, `insert into away (user_id, letter, book, heard_at, used_at, next_at) values ($1, $2, $3, $4, $5, $6)
			on conflict (user_id) do update set letter = excluded.letter, book = excluded.book, heard_at = excluded.heard_at, used_at = excluded.used_at, next_at = excluded.next_at`,
			u.id, sealed, box, now, l.Used, next)
		return err
	})
	if err != nil {
		return err
	}
	if book.Waiting == nil {
		book.Waiting = []awayText{}
	}
	return writeJSON(w, 200, map[string]any{"push": s.canText(), "texts": book.Waiting})
}

func (s *Server) awayDelete(w http.ResponseWriter, r *http.Request, u user) error {
	if _, err := s.db.Exec(r.Context(), `delete from away where user_id = $1`, u.id); err != nil {
		return err
	}
	w.WriteHeader(204)
	return nil
}

// MARK: When

// inHours is that moment, or the next morning if it's night for them.
func inHours(t time.Time, zone *time.Location) time.Time {
	t = t.In(zone)
	if h := t.Hour(); h >= lastHour {
		t = t.AddDate(0, 0, 1)
	} else if h >= firstHour {
		return t
	}
	return time.Date(t.Year(), t.Month(), t.Day(), firstHour, 30, 0, 0, zone)
}

func nextMorning(t time.Time, zone *time.Location) time.Time {
	t = t.In(zone).AddDate(0, 0, 1)
	return time.Date(t.Year(), t.Month(), t.Day(), firstHour, 30, 0, 0, zone)
}

// Look looks in on everyone who's due.
func (s *Server) Look(ctx context.Context) error {
	if !s.canText() {
		s.log.Info("texting first isn't set up: APPLE_PUSH_KEY_ID is empty")
		return nil
	}
	var wait sync.WaitGroup
	defer wait.Wait()
	slots := make(chan struct{}, looksAtOnce)
	for {
		slots <- struct{}{}
		// Taken for a while, so another machine leaves them alone. If this one stops halfway, they're due again after that.
		var uid string
		err := s.db.QueryRow(ctx, `update away set next_at = $1::timestamptz + interval '20 minutes' where user_id = (
			select a.user_id from away a join users u on u.id = a.user_id where a.next_at <= $1 and u.banned_at is null and u.consent_version >= $2
			order by a.next_at limit 1 for update of a skip locked) returning user_id`, s.now(), consentVersion).Scan(&uid)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		wait.Go(func() {
			defer func() { <-slots }()
			if err := s.lookIn(ctx, uid); err != nil && ctx.Err() == nil {
				s.log.Error("couldn't look in", "user", uid, "error", err.Error())
			}
		})
	}
}

type awayRow struct {
	l        letter
	book     awayBook
	heard    time.Time
	used     time.Time
	day      *time.Time
	spent    int64
	failures int
	zone     *time.Location
}

func (s *Server) awayRead(ctx context.Context, db rower, key []byte, uid string, lock string) (a awayRow, err error) {
	var sealed, book []byte
	if err = db.QueryRow(ctx, `select letter, book, heard_at, used_at, looks_day, looks_micros, failures from away where user_id = $1`+lock, uid).
		Scan(&sealed, &book, &a.heard, &a.used, &a.day, &a.spent, &a.failures); err != nil {
		return a, err
	}
	if err = openAway(key, sealed, uid, "letter", &a.l); err != nil {
		return a, err
	}
	if err = openAway(key, book, uid, "book", &a.book); err != nil {
		return a, err
	}
	a.zone, err = time.LoadLocation(a.l.Zone)
	return a, err
}

func (s *Server) lookIn(ctx context.Context, uid string) error {
	key, err := s.dataKey(ctx, uid)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil // deleted just now
	}
	if err != nil {
		return err
	}
	a, err := s.awayRead(ctx, s.db, key, uid, "")
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	now := s.now()
	// Never undoes what the phone said in the meantime.
	put := func(t *time.Time) error {
		_, err := s.db.Exec(ctx, `update away set next_at = $2 where user_id = $1 and heard_at = $3`, uid, t, a.heard)
		return err
	}
	at := func(t time.Time) error { t = inHours(t, a.zone); return put(&t) }
	today := func(t time.Time) bool { return sameDay(t, now, a.zone) }
	if a.day != nil && a.day.Format(time.DateOnly) != now.In(a.zone).Format(time.DateOnly) {
		a.spent = 0
	}
	away := now.Sub(a.used)
	p, err := s.plan(ctx, s.db, uid)
	if err != nil {
		return err
	}
	switch {
	case !inHours(now, a.zone).Equal(now):
		return at(now)
	case away < afterUse: // they have it in their hands
		return at(a.used.Add(afterUse))
	case away > giveUpAfter:
		// They've heard enough. Opening the app starts it again.
		return put(nil)
	case a.l.Busy && now.Sub(a.heard) < 3*time.Hour:
		return at(now.Add(betweenLooks))
	case a.spent > 0 && (away > 48*time.Hour || a.spent >= s.budget(p)/lookShare):
		t := nextMorning(now, a.zone)
		return put(&t)
	}

	recent, lately, last := []awayText{}, 0, time.Time{}
	for _, t := range a.book.Sent {
		if now.Sub(t.At) < 72*time.Hour {
			recent = append(recent, t)
		}
		if today(t.At) {
			lately++
		}
		last = t.At
	}
	maySay := lately < textsADay && now.Sub(last) > betweenTexts
	answer, cost, err := s.ask(ctx, uid, a, awayEvent(a, recent, max(0, textsADay-lately), maySay, now))
	if err != nil {
		var e *apiError
		if errors.As(err, &e) && (e.Type == "plan_needed" || e.Type == "budget_reached") {
			// Nothing left to think with. Opening the app starts it again.
			return put(nil)
		}
		s.log.Warn("couldn't look in, trying again later", "user", uid, "error", err.Error())
		// Soon at first, then less and less often.
		t := inHours(now.Add(time.Duration(min(20*math.Pow(2, float64(a.failures)), 360))*time.Minute), a.zone)
		_, err := s.db.Exec(ctx, `update away set failures = least(failures + 1, 10), next_at = $2, looks_day = $3, looks_micros = $4 where user_id = $1`,
			uid, t, now.In(a.zone).Format(time.DateOnly), a.spent+cost)
		return err
	}

	next := now.Add(3 * time.Hour)
	if t, err := time.ParseInLocation("2006-01-02T15:04", fmt.Sprintf("%.16s", answer.Next), a.zone); err == nil {
		next = t
	}
	if soonest, latest := now.Add(betweenLooks), now.Add(24*time.Hour); next.Before(soonest) {
		next = soonest
	} else if next.After(latest) {
		next = latest
	}
	next = inHours(next, a.zone)
	text := awayText{ID: fmt.Sprintf("away%x", randomBytes(6)), At: now.UTC().Truncate(time.Second), Text: cleanText(answer.Text), Note: cleanText(answer.Note)}
	if !maySay {
		text.Text = ""
	}
	var to *pushAddress
	err = pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		b, err := s.awayRead(ctx, tx, key, uid, " for update")
		if errors.Is(err, pgx.ErrNoRows) {
			return nil // turned off while it was thinking
		}
		if err != nil {
			return err
		}
		wanted := b.l.Wanted && b.l.Push != nil
		if (text.Text != "" || text.Note != "") && wanted && b.used.Equal(a.used) {
			// Kept before it's sent, so the app has it even if the notification gets lost.
			b.book.Waiting = lastOf(append(b.book.Waiting, text), 20)
			if text.Text != "" {
				b.book.Sent, to = lastOf(append(b.book.Sent, text), 12), b.l.Push
			}
		}
		box, err := s.sealAway(key, uid, "book", b.book)
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `update away set book = $2, next_at = $3, failures = 0, looks_day = $4, looks_micros = $5 where user_id = $1`,
			uid, box, map[bool]*time.Time{true: &next}[wanted], now.In(a.zone).Format(time.DateOnly), a.spent+max(cost, 1))
		return err
	})
	if err != nil {
		return err
	}
	outcome := "quiet"
	if to != nil {
		if outcome, err = s.text(ctx, *to, text); outcome == "gone" {
			// Nowhere to send a text, so there's no point in paying to think of one. The app sends its new address when it opens.
			_, err = s.db.Exec(ctx, `update away set next_at = null where user_id = $1`, uid)
		}
	}
	s.log.Info("looked in", "user", uid, "outcome", outcome, "cost_micros", cost, "next", next.UTC())
	return err
}

// lookShare: looking in takes at most a quarter of what a month may cost, spread over its days. There's always one look a day.
const lookShare = 4 * 30

func sameDay(a, b time.Time, zone *time.Location) bool {
	return a.In(zone).Format(time.DateOnly) == b.In(zone).Format(time.DateOnly)
}

func lastOf(all []awayText, n int) []awayText { return all[max(0, len(all)-n):] }

func cleanText(s string) string {
	return strings.TrimSpace(strings.NewReplacer("[quiet]", "", "**", "").Replace(s))
}

// MARK: Claude

type awayAnswer struct {
	Text string `json:"text"`
	Next string `json:"look_again_at"`
	Note string `json:"note_for_the_app"`
}

const awayRole = `# When the app is closed
When an <app_event> says you're looking in while the app is closed, you have no tools and can't change, log or schedule anything, so never say you did or will. You only choose whether to text them, as a notification on their phone.
Text when this moment is a good one and it helps them keep a promise or feel seen: before something they tend to skip, late enough that an open promise needs a push but early enough to still do it, the morning after a miss, a streak worth a word. Most looks end without a text. Don't repeat a check-in that's already set, something you said lately, or what they already told you.
Answer with these fields:
- text: the text, or empty to stay quiet. One or two short sentences in your usual voice, clear without opening the app. It can show on a locked phone that others see, so leave out weight, medical and other private things.
- look_again_at: when to look in again, in their time, like 2026-01-31T17:30. Pick a moment that matters for today's or tomorrow's promises. Looks happen between 7:00 and 22:00, and there may be only two or three in a day, so spend them well.
- note_for_the_app: empty, or something you'd want to change or check with your tools once they open the app, such as making a promise easier. Only when it's really worth it.`

func awayEvent(a awayRow, recent []awayText, left int, maySay bool, now time.Time) string {
	clock := func(layout string, t time.Time) string { return t.In(a.zone).Format(layout) }
	var b strings.Builder
	fmt.Fprintf(&b, "<app_snapshot>\n%s\n</app_snapshot>\n<app_event>\nThe app is closed and you're looking in.\nNow: %s, their time.\n", a.l.Context, clock("Monday 2 January 2006, 15:04", now))
	fmt.Fprintf(&b, "The snapshot is from %s. They last had the app open %s.\n", clock("Monday 2 January, 15:04", a.heard), clock("Monday 2 January, 15:04", a.used))
	if now.Sub(a.heard) > 30*time.Minute {
		b.WriteString("The phone hasn't sent anything since, so things may be done that you can't see. Never say or hint that they missed something because of that.\n")
	}
	if len(recent) == 0 {
		b.WriteString("You haven't texted them this way lately.\n")
	} else {
		b.WriteString("Texts you sent this way lately:\n")
		for _, t := range recent {
			fmt.Fprintf(&b, "- %s: %s\n", clock("Mon 15:04", t.At), strings.ReplaceAll(t.Text, "\n", " "))
		}
	}
	if maySay {
		fmt.Fprintf(&b, "You can send at most %d more today.\n", left)
	} else {
		b.WriteString("You can't text now: it's too soon after the last one, or today's are used up. Leave text empty.\n")
	}
	b.WriteString("</app_event>")
	return b.String()
}

// ask has Claude look at how things stand, inside the person's own budget like any other reply.
func (s *Server) ask(ctx context.Context, uid string, a awayRow, event string) (out awayAnswer, cost int64, err error) {
	str := map[string]string{"type": "string"}
	body, err := json.Marshal(map[string]any{
		"model": a.l.Model, "max_tokens": 8000, "stream": true, "thinking": map[string]string{"type": "adaptive"}, "fallbacks": "default",
		"system": a.l.System + "\n\n" + awayRole,
		"output_config": map[string]any{"effort": a.l.Effort, "format": map[string]any{"type": "json_schema", "schema": map[string]any{
			"type": "object", "additionalProperties": false, "required": []string{"text", "look_again_at", "note_for_the_app"},
			"properties": map[string]any{"text": str, "look_again_at": str, "note_for_the_app": str},
		}}},
		"messages": []any{map[string]string{"role": "user", "content": event}},
	})
	if err != nil {
		return out, 0, err
	}
	body, most, err := s.prepare(body, uid)
	if err != nil {
		return out, 0, err
	}
	hold, trial, err := s.reserve(ctx, uid, most)
	if err != nil {
		return out, 0, err
	}
	var m meter
	defer func() {
		t := m.total()
		c, serr := s.settle(uid, hold, trial, t, m.model)
		cost = c
		s.log.Info("looking in cost", "user", uid, "cost_micros", c, "tokens", t.split())
		if serr != nil {
			s.log.Error("usage not saved", "user", uid, "cost_micros", c, "error", serr.Error())
		}
	}()
	ctx, cancel := context.WithTimeout(ctx, 5*time.Minute)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, "POST", s.cfg.Claude.BaseURL+"/v1/messages", bytes.NewReader(body))
	if err != nil {
		return out, 0, err
	}
	req.Header.Set("content-type", "application/json")
	req.Header.Set("x-api-key", s.cfg.Claude.Key)
	req.Header.Set("anthropic-version", a.l.Version)
	for _, b := range strings.Split(a.l.Betas, ",") {
		if b = strings.TrimSpace(b); allowedBetas[b] {
			req.Header.Add("anthropic-beta", b)
		}
	}
	res, err := s.claude.Do(req)
	if err != nil {
		return out, 0, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return out, 0, s.claudeRefusal(res)
	}
	var said strings.Builder
	var why string
	for lines := bufio.NewReader(res.Body); ; {
		line, err := lines.ReadBytes('\n')
		m.read(line)
		if data, ok := bytes.CutPrefix(line, []byte("data:")); ok {
			var e struct {
				Block *struct{ Type string } `json:"content_block"`
				Delta struct {
					Type, Text string
					Stop       string `json:"stop_reason"`
				}
			}
			json.Unmarshal(data, &e)
			if e.Block != nil && e.Block.Type == "fallback" {
				said.Reset() // another model starts over
			}
			if e.Delta.Type == "text_delta" {
				said.WriteString(e.Delta.Text)
			}
			if e.Delta.Stop != "" {
				why = e.Delta.Stop
			}
		}
		if err == io.EOF {
			break
		}
		if err != nil {
			return out, 0, err
		}
	}
	if why != "end_turn" {
		return out, 0, fmt.Errorf("the reply ended with %q", why)
	}
	if err := json.Unmarshal([]byte(said.String()), &out); err != nil {
		return out, 0, errors.New("the reply wasn't what was asked for")
	}
	return out, 0, nil
}

// MARK: Apple

// pushPass proves to Apple who's sending. It wants a new one at least every hour, and not more often than every 20 minutes.
func (s *Server) pushPass() (string, error) {
	s.passLock.Lock()
	defer s.passLock.Unlock()
	if s.pass != "" && time.Since(s.passMade) < 40*time.Minute {
		return s.pass, nil
	}
	p, err := signES256(s.cfg.Apple.PushKey, s.cfg.Apple.PushKeyID, jwt.MapClaims{"iss": s.cfg.Apple.TeamID, "iat": time.Now().Unix()})
	if err == nil {
		s.pass, s.passMade = p, time.Now()
	}
	return p, err
}

// text sends a notification. Apple carries what it says, so nothing goes in but the coach's own words.
func (s *Server) text(ctx context.Context, to pushAddress, t awayText) (outcome string, err error) {
	short := []rune(t.Text)
	for len(string(short)) > 2500 { // Apple takes 4 KB in all. The app gets the whole text from here.
		short = short[:len(short)-50]
	}
	aps := map[string]any{"alert": map[string]string{"title": "Coach", "body": string(short)}, "thread-id": "coach"}
	if to.Sound != "" {
		aps["sound"] = to.Sound
	}
	body, err := json.Marshal(map[string]any{"aps": aps, "coach": map[string]string{"id": t.ID, "at": t.At.Format(time.RFC3339)}})
	if err != nil {
		return "", err
	}
	for try := 0; ; try++ {
		if outcome, err = s.sendPush(ctx, to, body); outcome != "unreachable" || try == 2 {
			return outcome, err
		}
		select {
		case <-ctx.Done():
			return outcome, ctx.Err()
		case <-time.After(time.Duration(try+1) * 2 * time.Second):
		}
	}
}

func (s *Server) sendPush(ctx context.Context, to pushAddress, body []byte) (string, error) {
	pass, err := s.pushPass()
	if err != nil {
		return "refused", err
	}
	host := s.cfg.Apple.PushURL
	if to.Sandbox {
		host = s.cfg.Apple.PushTestURL
	}
	req, err := http.NewRequestWithContext(ctx, "POST", host+"/3/device/"+to.Token, bytes.NewReader(body))
	if err != nil {
		return "refused", err
	}
	req.Header.Set("authorization", "bearer "+pass)
	req.Header.Set("apns-topic", s.cfg.BundleID)
	req.Header.Set("apns-push-type", "alert")
	req.Header.Set("apns-priority", "10")
	req.Header.Set("apns-expiration", fmt.Sprint(time.Now().Add(6*time.Hour).Unix()))
	res, err := s.out.Do(req)
	if err != nil {
		// The address is the phone's, so it stays out of the log.
		return "unreachable", errors.New("couldn't reach Apple to send a text")
	}
	defer res.Body.Close()
	var why struct{ Reason string }
	json.NewDecoder(io.LimitReader(res.Body, 4<<10)).Decode(&why)
	switch {
	case res.StatusCode == 200:
		return "texted", nil
	case res.StatusCode == 410, why.Reason == "BadDeviceToken", why.Reason == "DeviceTokenNotForTopic", why.Reason == "Unregistered":
		return "gone", nil
	case res.StatusCode >= 500, res.StatusCode == 429:
		return "unreachable", fmt.Errorf("Apple said %d to a text", res.StatusCode)
	}
	return "refused", fmt.Errorf("Apple turned a text down: %d %.60s", res.StatusCode, why.Reason)
}
