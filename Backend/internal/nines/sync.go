package nines

import (
	"context"
	"encoding/json"
	"net/http"
	"regexp"
	"strconv"

	"github.com/jackc/pgx/v5"
)

// What the app may back up. Its working notes with Claude stay on the phone.
var syncedKinds = map[string]bool{
	"profile": true, "prefs": true, "plan": true, "planVersion": true, "entry": true, "honestDay": true, "session": true,
	"food": true, "measurement": true, "checkIn": true, "chat": true, "drill": true, "mealPlan": true, "milestone": true,
}

// A record that the phone locked with a key we don't have. Its key is a keyed hash, so not even that says what it is.
const lockedKind = "locked"

var lockShape = regexp.MustCompile(`^[0-9a-f]{16}$`)

const (
	mostChanges   = 500
	mostRecord    = 720 << 10 // locked, half a megabyte takes a third more
	mostRecords   = 200_000
	mostPush      = 8 << 20
	mostBackup    = 50 << 20 // everything one person has here, years of logging
	recordsInPull = 500
)

type record struct {
	Kind    string          `json:"kind"`
	Key     string          `json:"key"`
	Order   float64         `json:"order"`
	Payload json.RawMessage `json:"payload,omitempty"` // nothing means deleted
	Rev     int64           `json:"rev,omitempty"`
}

// dataKey only opens for the Apple ID the account was made with, so changing that in the database doesn't open someone's backup.
func (s *Server) dataKey(ctx context.Context, uid string) ([]byte, error) {
	var box []byte
	var sub string
	if err := s.db.QueryRow(ctx, `select data_key, coalesce(apple_sub, '') from users where id = $1`, uid).Scan(&box, &sub); err != nil {
		return nil, err
	}
	key, err := s.cfg.unwrap(box, aboutKey(uid, sub))
	if err != nil {
		return s.cfg.unwrap(box, "data:"+uid) // until bind has been everywhere
	}
	return key, nil
}

func aboutKey(uid, sub string) string { return "data:" + uid + ":" + sub }

func about(uid, kind, key string) string { return "record:" + uid + ":" + kind + ":" + key }

// push saves changes from the phone. The last one to arrive wins, and sending the same ones twice does no harm.
func (s *Server) push(w http.ResponseWriter, r *http.Request, u user) error {
	if u.banned {
		return s.errClosed()
	}
	if u.consent < consentVersion {
		return errConsent
	}
	done, err := s.room.take(u.id, size(r, mostPush))
	if err != nil {
		return err
	}
	defer done()
	var in struct {
		// The fingerprint of the key these are locked with. The first one to arrive counts.
		Lock    string
		Changes []record
	}
	if err := readJSON(w, r, mostPush, &in); err != nil {
		return err
	}
	if len(in.Changes) > mostChanges {
		return fail(413, "too_large", "Send fewer changes at once.")
	}
	if in.Lock != "" && !lockShape.MatchString(in.Lock) {
		return fail(400, "invalid_request_error", "That key's name can't be read.")
	}
	ctx := r.Context()
	key, err := s.dataKey(ctx, u.id)
	if err != nil {
		return err
	}
	for _, c := range in.Changes {
		if in.Lock != "" && c.Kind != lockedKind {
			return fail(400, "invalid_request_error", "Everything has to be locked.")
		}
		if (!syncedKinds[c.Kind] && c.Kind != lockedKind) || c.Key == "" || len(c.Key) > 300 || len(c.Payload) > mostRecord {
			return fail(400, "invalid_request_error", "One of the changes can't be saved.")
		}
	}
	var rev int64
	err = pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		// The lock keeps numbers in order: nobody can see 8 and miss a 7 that's still on its way.
		var lock string
		if err := tx.QueryRow(ctx, `update users set rev = rev + $2, lock_id = coalesce(lock_id, nullif($3, '')) where id = $1 returning rev, coalesce(lock_id, '')`, u.id, len(in.Changes), in.Lock).Scan(&rev, &lock); err != nil {
			return err
		}
		if in.Lock == "" && lock != "" {
			// An old version of the app. Nothing readable is added next to what's locked.
			return fail(400, "invalid_request_error", "Update Nines to keep your backup going.")
		}
		if in.Lock != "" && in.Lock != lock {
			// Another phone made a key first. Mixing two would leave part of it unreadable to each.
			return fail(409, "other_lock", "Your backup is locked with another key.")
		}
		b := &pgx.Batch{}
		for i, c := range in.Changes {
			var body []byte
			if len(c.Payload) > 0 && string(c.Payload) != "null" {
				body = seal(key, c.Payload, about(u.id, c.Kind, c.Key))
			}
			b.Queue(`insert into records (user_id, kind, key, ord, body, rev) values ($1, $2, $3, $4, $5, $6)
				on conflict (user_id, kind, key) do update set ord = excluded.ord, body = excluded.body, rev = excluded.rev, updated_at = now()`,
				u.id, c.Kind, c.Key, c.Order, body, rev-int64(len(in.Changes))+int64(i)+1)
		}
		if err := tx.SendBatch(ctx, b).Close(); err != nil {
			return err
		}
		var n, bytes int64
		// The 100 is for what a row takes up besides its contents.
		if err := tx.QueryRow(ctx, `select count(*), coalesce(sum(100 + length(key) + coalesce(octet_length(body), 0)), 0)::bigint from records where user_id = $1`, u.id).Scan(&n, &bytes); err != nil {
			return err
		}
		if n > mostRecords || bytes > mostBackup {
			return fail(413, "too_large", "This account's backup is full.")
		}
		return nil
	})
	if err != nil {
		return err
	}
	note(ctx, "changes", len(in.Changes))
	return writeJSON(w, 200, map[string]int64{"rev": rev})
}

func (s *Server) pull(w http.ResponseWriter, r *http.Request, u user) error {
	ctx := r.Context()
	since, err := strconv.ParseInt(r.URL.Query().Get("since"), 10, 64)
	if err != nil || since < 0 {
		return fail(400, "invalid_request_error", "Say where to start.")
	}
	done, err := s.room.take(u.id, mostPush)
	if err != nil {
		return err
	}
	defer done()
	key, err := s.dataKey(ctx, u.id)
	if err != nil {
		return err
	}
	rows, err := s.db.Query(ctx, `select kind, key, ord, body, rev from records where user_id = $1 and rev > $2 order by rev limit $3`, u.id, since, recordsInPull+1)
	if err != nil {
		return err
	}
	recs, more, err := readRecords(rows, key, u.id, 4<<20)
	if err != nil {
		return err
	}
	if len(recs) > recordsInPull {
		more = true
		recs = recs[:recordsInPull]
	}
	rev := since
	if len(recs) > 0 {
		rev = recs[len(recs)-1].Rev
	}
	return writeJSON(w, 200, map[string]any{"changes": recs, "rev": rev, "more": more})
}

// readRecords stops once it has about `most` bytes. Zero means all of them.
func readRecords(rows pgx.Rows, key []byte, uid string, most int) ([]record, bool, error) {
	defer rows.Close()
	out, size := []record{}, 0
	for rows.Next() {
		if most > 0 && size > most {
			return out, true, nil
		}
		var c record
		var body []byte
		if err := rows.Scan(&c.Kind, &c.Key, &c.Order, &body, &c.Rev); err != nil {
			return nil, false, err
		}
		if body != nil {
			plain, err := open(key, body, about(uid, c.Kind, c.Key))
			if err != nil {
				return nil, false, err
			}
			c.Payload = plain
			size += len(plain)
		}
		out = append(out, c)
	}
	return out, false, rows.Err()
}

// startOver throws the backup away, for someone who lost the key to it. The next phone to save something brings a new one.
func (s *Server) startOver(w http.ResponseWriter, r *http.Request, u user) error {
	err := pgx.BeginFunc(r.Context(), s.db, func(tx pgx.Tx) error {
		if _, err := tx.Exec(r.Context(), `update users set lock_id = null where id = $1`, u.id); err != nil {
			return err
		}
		_, err := tx.Exec(r.Context(), `delete from records where user_id = $1`, u.id)
		return err
	})
	if err != nil {
		return err
	}
	return s.getAccount(w, r, u)
}
