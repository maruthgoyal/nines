package nines

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"sync"
	"time"
	_ "time/tzdata" // the container has no time zones of its own

	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"
)

// The coach can text first while the app is closed. All of that happens on the phone: it looks at how things stand, asks
// Claude, and shows the text. From here it only gets a silent nudge at the right moment, which says nothing.
//
// `nines look` nudges everyone who's due and stops. A scheduler runs it every 30 minutes.

const (
	firstHour, lastHour = 7, 22 // on their clock
	betweenNudges       = 3 * time.Hour
	giveUpAfter         = 14 * 24 * time.Hour
	nudgesAtOnce        = 8
)

var pushTokenShape = regexp.MustCompile(`^[0-9a-fA-F]{32,200}$`)

func (s *Server) canNudge() bool { return s.cfg.Apple.PushKey != nil && s.cfg.Apple.PushKeyID != "" }

// nudgePut is a phone that wants to be woken, and when. Each time it's heard from, it's looked after for another two weeks.
func (s *Server) nudgePut(w http.ResponseWriter, r *http.Request, u user) error {
	if u.banned {
		return s.errClosed()
	}
	var in struct {
		Token string
		// Copies installed from Xcode use Apple's test service.
		Sandbox bool
		Zone    string
		// Left out, it's three hours from now.
		Next *time.Time
	}
	if err := readJSON(w, r, 4<<10, &in); err != nil {
		return err
	}
	zone, err := time.LoadLocation(in.Zone)
	if err != nil || in.Zone == "" || len(in.Zone) > 60 || !pushTokenShape.MatchString(in.Token) {
		return fail(400, "invalid_request_error", "That couldn't be read.")
	}
	if !s.canNudge() {
		return writeJSON(w, 200, map[string]bool{"push": false})
	}
	now := s.now()
	next := now.Add(betweenNudges)
	if in.Next != nil && in.Next.After(now) && in.Next.Before(now.Add(24*time.Hour)) {
		next = *in.Next
	}
	if _, err := s.db.Exec(r.Context(), `insert into nudges (user_id, token, sandbox, zone, heard_at, next_at) values ($1, $2, $3, $4, $5, $6)
		on conflict (user_id) do update set token = excluded.token, sandbox = excluded.sandbox, zone = excluded.zone, heard_at = excluded.heard_at, next_at = excluded.next_at`,
		u.id, s.cfg.wrap([]byte(in.Token), "push:"+u.id), in.Sandbox, in.Zone, now, inHours(next, zone)); err != nil {
		return err
	}
	return writeJSON(w, 200, map[string]bool{"push": true})
}

func (s *Server) nudgeDelete(w http.ResponseWriter, r *http.Request, u user) error {
	if _, err := s.db.Exec(r.Context(), `delete from nudges where user_id = $1`, u.id); err != nil {
		return err
	}
	w.WriteHeader(204)
	return nil
}

// oldAway answers versions of the app that still send how things stand. Nothing of it is kept, and they look in by themselves.
func (s *Server) oldAway(w http.ResponseWriter, r *http.Request, u user) error {
	return writeJSON(w, 200, map[string]any{"push": false, "texts": []string{}})
}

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

// Look nudges every phone that's due.
func (s *Server) Look(ctx context.Context) error {
	if !s.canNudge() {
		s.log.Info("waking phones isn't set up: APPLE_PUSH_KEY_ID is empty")
		return nil
	}
	var wait sync.WaitGroup
	defer wait.Wait()
	slots := make(chan struct{}, nudgesAtOnce)
	for {
		slots <- struct{}{}
		// The next one is set first, so another machine leaves them alone and one that Apple can't take now is tried again later.
		var uid, zone string
		var box []byte
		var sandbox bool
		var due time.Time
		err := s.db.QueryRow(ctx, `update nudges set next_at = $1::timestamptz + $3::interval where user_id = (
			select n.user_id from nudges n join users u on u.id = n.user_id where n.next_at <= $1 and n.heard_at > $2 and u.banned_at is null
			order by n.next_at limit 1 for update of n skip locked) returning user_id, token, sandbox, zone, next_at`, s.now(), s.now().Add(-giveUpAfter), betweenNudges).
			Scan(&uid, &box, &sandbox, &zone, &due)
		if errors.Is(err, pgx.ErrNoRows) {
			<-slots
			return nil
		}
		if err != nil {
			return err
		}
		wait.Go(func() {
			defer func() { <-slots }()
			if err := s.nudge(ctx, uid, box, sandbox, zone, due); err != nil && ctx.Err() == nil {
				s.log.Error("couldn't nudge", "user", uid, "error", err.Error())
			}
		})
	}
}

func (s *Server) nudge(ctx context.Context, uid string, box []byte, sandbox bool, zone string, next time.Time) error {
	place, err := time.LoadLocation(zone)
	if err != nil {
		return err
	}
	if day := inHours(next, place); !day.Equal(next) {
		if _, err := s.db.Exec(ctx, `update nudges set next_at = $2 where user_id = $1 and next_at = $3`, uid, day, next); err != nil {
			return err
		}
	}
	if now := s.now(); !inHours(now, place).Equal(now) {
		return nil // night for them
	}
	token, err := s.cfg.unwrap(box, "push:"+uid)
	if err != nil {
		return err
	}
	outcome, err := s.sendPush(ctx, string(token), sandbox, false, []byte(`{"aps":{"content-available":1},"look":true}`))
	if outcome == "gone" {
		// The app sends its new address when it opens.
		_, err = s.db.Exec(ctx, `delete from nudges where user_id = $1`, uid)
	}
	s.log.Info("nudged", "user", uid, "outcome", outcome)
	return err
}

// Hello shows one person a test notification right away, whatever the hour, and wakes the app behind it like a nudge does.
// With the app open nothing shows, as for the coach's own texts.
func (s *Server) Hello(ctx context.Context, uid string) error {
	if !s.canNudge() {
		return errors.New("waking phones isn't set up: APPLE_PUSH_KEY_ID is empty")
	}
	var box []byte
	var sandbox bool
	err := s.db.QueryRow(ctx, `select token, sandbox from nudges where user_id::text = $1`, uid).Scan(&box, &sandbox)
	if errors.Is(err, pgx.ErrNoRows) {
		return errors.New("nobody by that id has a phone that wants to be woken")
	}
	if err != nil {
		return err
	}
	token, err := s.cfg.unwrap(box, "push:"+uid)
	if err != nil {
		return err
	}
	outcome, err := s.sendPush(ctx, string(token), sandbox, true, []byte(`{"aps":{"alert":{"title":"Coach","body":"Test push. If you can read this, I can reach you."},"sound":"default","content-available":1},"look":true}`))
	s.log.Info("said hello", "user", uid, "outcome", outcome)
	if err == nil && outcome != "nudged" {
		err = fmt.Errorf("Apple doesn't know that phone any more")
	}
	return err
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

func (s *Server) sendPush(ctx context.Context, token string, sandbox, shown bool, body []byte) (string, error) {
	pass, err := s.pushPass()
	if err != nil {
		return "refused", err
	}
	host := s.cfg.Apple.PushURL
	if sandbox {
		host = s.cfg.Apple.PushTestURL
	}
	req, err := http.NewRequestWithContext(ctx, "POST", host+"/3/device/"+token, bytes.NewReader(body))
	if err != nil {
		return "refused", err
	}
	req.Header.Set("authorization", "bearer "+pass)
	req.Header.Set("apns-topic", s.cfg.BundleID)
	kind, priority := "background", "5"
	if shown {
		kind, priority = "alert", "10"
	}
	req.Header.Set("apns-push-type", kind)
	req.Header.Set("apns-priority", priority)
	req.Header.Set("apns-expiration", fmt.Sprint(time.Now().Add(time.Hour).Unix()))
	res, err := s.out.Do(req)
	if err != nil {
		// The address is the phone's, so it stays out of the log.
		return "unreachable", errors.New("couldn't reach Apple to wake a phone")
	}
	defer res.Body.Close()
	var why struct{ Reason string }
	json.NewDecoder(io.LimitReader(res.Body, 4<<10)).Decode(&why)
	switch {
	case res.StatusCode == 200:
		return "nudged", nil
	case res.StatusCode == 410, why.Reason == "BadDeviceToken", why.Reason == "DeviceTokenNotForTopic", why.Reason == "Unregistered":
		return "gone", nil
	case res.StatusCode >= 500, res.StatusCode == 429:
		return "unreachable", fmt.Errorf("Apple said %d to a nudge", res.StatusCode)
	}
	return "refused", fmt.Errorf("Apple turned a nudge down: %d %.60s", res.StatusCode, why.Reason)
}
