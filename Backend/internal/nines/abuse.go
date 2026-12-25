package nines

import (
	"context"
	"net/netip"
	"time"

	"github.com/jackc/pgx/v5"
)

// What may point to abuse. None of it closes an account by itself, because each has innocent causes:
// a person looks and decides. Budgets cap the damage until then.
const (
	signalTampered = "tampered"       // asked for something the app never asks for, or sent a made-up receipt
	signalRefused  = "refused"        // Claude's safety checks stopped the reply
	signalReceipt  = "others_receipt" // used a subscription that belongs to another account
	signalRefund   = "refund"         // Apple gave the money back
)

// reason is why someone is worth a look.
type reason struct {
	UserID string
	Email  string
	Kind   string
	N      int64
}

func (r reason) String() string {
	switch r.Kind {
	case signalTampered:
		return "Sent requests the app never makes"
	case signalRefused:
		return "Claude's safety checks stopped replies"
	case signalReceipt:
		return "Tried someone else's subscription"
	case signalRefund:
		return "Got refunds from Apple"
	case "phones":
		return "Phones used this week"
	case "network":
		return "New accounts from the same network in a week"
	case "fast":
		return "Days with half a month's coaching or more"
	}
	return r.Kind
}

func (s *Server) today() time.Time { return s.now().UTC().Truncate(24 * time.Hour) }

// signal notes that something odd happened. It never gets in the way of the request.
func (s *Server) signal(uid, kind string) {
	s.m.signals.WithLabelValues(kind).Inc()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if _, err := s.db.Exec(ctx, `insert into signals as old (user_id, kind, day) select id, $2, $3 from users where id = $1
		on conflict (user_id, kind, day) do update set n = old.n + 1`, uid, kind, s.today()); err != nil {
		s.log.Warn("signal not saved", "user", uid, "kind", kind, "error", err.Error())
	}
}

// suspects are the reasons to look at someone that nobody has looked at yet.
func (s *Server) suspects(ctx context.Context) ([]reason, error) {
	rows, err := s.db.Query(ctx, `with why as (
			select g.user_id, g.kind, sum(g.n)::bigint as n from signals g join users u on u.id = g.user_id
				where g.day > $1::date - case g.kind when 'refund' then 365 else 30 end
					and (u.reviewed_at is null or g.day > (u.reviewed_at at time zone 'UTC')::date)
				group by 1, 2 having sum(g.n) >= case g.kind when 'refund' then 2 when 'others_receipt' then 3 else 5 end
			union all
			select g.user_id, 'phones', count(*) from sessions g join users u on u.id = g.user_id
				where g.last_used_at > now() - interval '7 days'
				group by 1, 2, u.reviewed_at having count(*) >= 6 and (u.reviewed_at is null or max(g.created_at) > u.reviewed_at)
			union all
			select u.id, 'network', g.n from users u join (
					select network, count(*) as n, max(created_at) as newest from users
					where network is not null and created_at > now() - interval '7 days' group by 1 having count(*) >= 4
				) g using (network) where u.created_at > now() - interval '7 days' and (u.reviewed_at is null or g.newest > u.reviewed_at)
			union all
			select g.user_id, 'fast', count(*) from usage_days g join users u on u.id = g.user_id
				where g.day > $1::date - 30 and g.cost_micros * 2 >= coalesce(u.monthly_micros, $2) and (u.reviewed_at is null or g.day > (u.reviewed_at at time zone 'UTC')::date)
				group by 1, 2
		)
		select why.user_id, coalesce(u.email, ''), why.kind, why.n from why join users u on u.id = why.user_id
		where u.banned_at is null order by count(*) over (partition by why.user_id) desc, why.user_id, why.kind`, s.today(), s.cfg.Claude.MonthlyMicros)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowToStructByPos[reason])
}

// flag says so once for each person who's worth a look.
func (s *Server) flag(ctx context.Context) error {
	all, err := s.suspects(ctx)
	if err != nil {
		return err
	}
	ids := []string{}
	for _, r := range all {
		ids = append(ids, r.UserID)
	}
	t, err := s.db.Exec(ctx, `update users set flagged_at = now() where id = any($1::uuid[]) and (flagged_at is null or flagged_at < reviewed_at)`, ids)
	if err != nil {
		return err
	}
	people := map[string]bool{}
	for _, id := range ids {
		people[id] = true
	}
	s.m.suspects.Set(float64(len(people)))
	if t.RowsAffected() > 0 {
		s.log.Error("Someone may be abusing the app. See the admin page.", "new", t.RowsAffected(), "waiting", len(people))
	}
	return nil
}

// network is where a new account comes from, unreadable without the server's key. One IPv6 connection has
// a whole /64 to pick addresses from, so that counts as one.
func (s *Server) network(ip string) []byte {
	a, err := netip.ParseAddr(ip)
	if err != nil {
		return nil
	}
	if a = a.Unmap(); a.Is6() {
		p, _ := a.WithZone("").Prefix(64)
		a = p.Addr()
	}
	return s.cfg.keyed("network", a.String())
}

func (s *Server) errClosed() error {
	return fail(403, "account_closed", "This account was closed for breaking the terms. If you have a plan, cancel it in your iPhone's Settings so you aren't charged again. If this is a mistake, write to "+s.cfg.SupportEmail+".")
}
