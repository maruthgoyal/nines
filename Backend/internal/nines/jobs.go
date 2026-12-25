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
// A serverless host runs Chores a few times a day instead.
func (s *Server) Work(ctx context.Context) {
	jobs, house, look := time.NewTicker(5*time.Second), time.NewTicker(10*time.Minute), time.NewTicker(time.Minute)
	defer look.Stop()
	defer jobs.Stop()
	defer house.Stop()
	s.housekeeping(ctx)
	for {
		select {
		case <-ctx.Done():
			return
		case <-jobs.C:
			if err := s.runJobs(ctx); err != nil && ctx.Err() == nil {
				s.log.Error("jobs", "error", err.Error())
			}
		case <-look.C:
			if s.canNudge() {
				if err := s.Look(ctx); err != nil && ctx.Err() == nil {
					s.log.Error("look", "error", err.Error())
				}
			}
		case <-house.C:
			s.housekeeping(ctx)
			if err := s.flag(ctx); err != nil && ctx.Err() == nil {
				s.log.Error("flag", "error", err.Error())
			}
		}
	}
}

// runJobs does everything that's due.
func (s *Server) runJobs(ctx context.Context) error {
	for {
		if did, err := s.workOnce(ctx); !did || err != nil {
			return err
		}
	}
}

// runJobsNow is for right after work was saved, so it's usually done by the time the phone gets its answer.
// What doesn't work out stays saved for later.
func (s *Server) runJobsNow(ctx context.Context) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 8*time.Second)
	defer cancel()
	if err := s.runJobs(ctx); err != nil {
		s.log.Warn("jobs left for later", "error", err.Error())
	}
}

// Chores is one round of everything Work does, and says out loud what needs a person to look at it.
func (s *Server) Chores(ctx context.Context) error {
	if err := s.runJobs(ctx); err != nil {
		return err
	}
	s.housekeeping(ctx)
	var waiting, subscribers int64
	var oldest, cost float64
	if err := s.db.QueryRow(ctx, `select (select count(*) from jobs), (select coalesce(extract(epoch from now() - min(created_at)), 0)::float8 from jobs),
		(select count(distinct user_id) from subscriptions where valid_until > now() and not sandbox),
		(select coalesce(sum(cost_micros), 0)::float8 / 1e6 from usage_months where month = $1)`, s.month()).Scan(&waiting, &oldest, &subscribers, &cost); err != nil {
		return err
	}
	s.log.Info("chores done", "subscribers", subscribers, "claude_usd_this_month", cost, "jobs_waiting", waiting)
	if oldest > 86400 {
		s.log.Error("Apple hasn't been told about a deleted account for a day. See last_error in the jobs table.")
	}
	var size int64
	if err := s.db.QueryRow(ctx, `select pg_database_size(current_database())`).Scan(&size); err != nil {
		return err
	}
	if size > s.cfg.DatabaseAlert {
		s.log.Error("The database is filling up. Give it more space, then raise DATABASE_ALERT_MB.", "mb", size>>20)
	}
	if err := s.flag(ctx); err != nil {
		return err
	}
	rows, err := s.db.Query(ctx, `select app_version from crash_reports where created_at > now() - interval '1 day' group by 1 having count(*) > 20`)
	if err != nil {
		return err
	}
	crashing, err := pgx.CollectRows(rows, pgx.RowTo[string])
	for _, v := range crashing {
		s.log.Error("The app crashes a lot. See crash_reports.", "app_version", v)
	}
	return err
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
		return s.appleRevoke(ctx, f.AppleRefresh)
	default:
		return fmt.Errorf("no job called %s", kind)
	}
}

func (s *Server) housekeeping(ctx context.Context) {
	for _, q := range []string{
		`delete from sessions where expires_at < now()`,
		`delete from used_nonces where expires_at < now()`,
		`delete from usage_holds where expires_at < now() - interval '7 days'`,
		`delete from away`, // what the coach knew here before it moved to the phone
		`delete from nudges where heard_at < now() - interval '30 days'`,
		`delete from spent_trials where expires_at < now()`,
		`update users set network = null where network is not null and created_at < now() - interval '30 days'`,
		`delete from usage_days where day < now() - interval '90 days'`,
		`delete from trial_days where day < now() - interval '90 days'`,
		`delete from signals where day < now() - interval '1 year'`,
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
	var n float64
	if err := s.db.QueryRow(ctx, `select count(distinct user_id) from subscriptions where valid_until > now() and not sandbox`).Scan(&n); err == nil {
		s.m.subscribers.Set(n)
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
	// Anyone can send these, so together they get a fixed amount of space. What doesn't fit is only counted.
	if _, err := s.db.Exec(r.Context(), `insert into crash_reports (app_version, os_version, report) select $1, $2, $3
		where (select coalesce(sum(pg_column_size(report)), 0) from crash_reports) < 20 << 20`, in.AppVersion, in.OSVersion, in.Report); err != nil {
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
