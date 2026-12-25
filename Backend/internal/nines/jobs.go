package nines

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"regexp"
	"time"

	"github.com/jackc/pgx/v5"
)

// enqueue saves work that must happen even if this machine stops. The payload is encrypted: it can hold tokens.
func (s *Server) enqueue(ctx context.Context, tx pgx.Tx, kind string, v any) error {
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `insert into jobs (kind, payload) values ($1, $2)`, kind, s.cfg.wrap(b, "job:"+kind))
	return err
}

// Work runs jobs and housekeeping until told to stop. Any number of machines can do it at once.
func (s *Server) Work(ctx context.Context) {
	jobs, house := time.NewTicker(5*time.Second), time.NewTicker(10*time.Minute)
	defer jobs.Stop()
	defer house.Stop()
	s.housekeeping(ctx)
	for {
		select {
		case <-ctx.Done():
			return
		case <-jobs.C:
			for {
				did, err := s.workOnce(ctx)
				if err != nil && ctx.Err() == nil {
					s.log.Error("jobs", "error", err.Error())
				}
				if !did || err != nil {
					break
				}
			}
		case <-house.C:
			s.housekeeping(ctx)
		}
	}
}

func (s *Server) workOnce(ctx context.Context) (did bool, err error) {
	err = pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		var id int64
		var kind string
		var box []byte
		var attempts int
		err := tx.QueryRow(ctx, `select id, kind, payload, attempts from jobs where run_at <= now() order by run_at limit 1 for update skip locked`).Scan(&id, &kind, &box, &attempts)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		did = true
		// Shorter than the database lets a transaction sit idle.
		jctx, cancel := context.WithTimeout(ctx, 25*time.Second)
		defer cancel()
		if jerr := s.runJob(jctx, kind, box); jerr != nil {
			s.m.jobs.WithLabelValues(kind, "failed").Inc()
			s.log.Error("job failed", "job", id, "kind", kind, "attempts", attempts+1, "error", jerr.Error())
			wait := time.Duration(math.Min(math.Pow(2, float64(attempts))*30, 6*3600)) * time.Second
			_, err = tx.Exec(ctx, `update jobs set attempts = attempts + 1, run_at = now() + $2, last_error = $3 where id = $1`, id, wait, jerr.Error())
			return err
		}
		s.m.jobs.WithLabelValues(kind, "ok").Inc()
		_, err = tx.Exec(ctx, `delete from jobs where id = $1`, id)
		return err
	})
	return did, err
}

func (s *Server) runJob(ctx context.Context, kind string, box []byte) error {
	b, err := s.cfg.unwrap(box, "job:"+kind)
	if err != nil {
		return err
	}
	switch kind {
	case "farewell":
		var f farewell
		if err := json.Unmarshal(b, &f); err != nil {
			return err
		}
		return s.sayFarewell(ctx, f)
	default:
		return fmt.Errorf("no job called %s", kind)
	}
}

func (s *Server) housekeeping(ctx context.Context) {
	for _, q := range []string{
		`delete from sessions where expires_at < now()`,
		`delete from used_nonces where expires_at < now()`,
		`delete from usage_holds where expires_at < now()`,
		`delete from spent_trials where expires_at < now()`,
		`delete from crash_reports where created_at < now() - interval '90 days'`,
	} {
		if _, err := s.db.Exec(ctx, q); err != nil && ctx.Err() == nil {
			s.log.Error("housekeeping", "error", err.Error())
		}
	}
	s.recheckSubscriptions(ctx)
	var waiting, oldest float64
	if err := s.db.QueryRow(ctx, `select count(*), coalesce(extract(epoch from now() - min(created_at)), 0)::float8 from jobs`).Scan(&waiting, &oldest); err == nil {
		s.m.jobsWaiting.Set(waiting)
		s.m.oldestJob.Set(oldest)
	}
	for _, p := range []string{"apple", "stripe"} {
		var n float64
		if err := s.db.QueryRow(ctx, `select count(distinct user_id) from subscriptions where provider = $1 and valid_until > now() and not sandbox`, p).Scan(&n); err == nil {
			s.m.subscribers.WithLabelValues(p).Set(n)
		}
	}
}

var versionShape = regexp.MustCompile(`^\d{1,3}(\.\d{1,3}){0,2}$`)

// crash keeps what iOS says about a crash. It isn't tied to an account.
func (s *Server) crash(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		AppVersion string          `json:"app_version"`
		OSVersion  string          `json:"os_version"`
		Report     json.RawMessage `json:"report"`
	}
	if err := readJSON(w, r, 512<<10, &in); err != nil {
		return err
	}
	if len(in.AppVersion) > 40 || len(in.OSVersion) > 80 || len(in.Report) == 0 {
		return fail(400, "invalid_request_error", "That isn't a crash report.")
	}
	if _, err := s.db.Exec(r.Context(), `insert into crash_reports (app_version, os_version, report) values ($1, $2, $3)`, in.AppVersion, in.OSVersion, in.Report); err != nil {
		return err
	}
	// Anyone can send one, so an unknown version can't be allowed to make a new metric each time.
	v := "other"
	if versionShape.MatchString(in.AppVersion) {
		v = in.AppVersion
	}
	s.m.crashes.WithLabelValues(v).Inc()
	w.WriteHeader(204)
	return nil
}
