package nines

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// bind ties accounts and sign-ins from before 26 December 2026 to their owner. Once it has run, it and what refers to it can go.
func (s *Server) bind(ctx context.Context) error {
	return pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		type row struct {
			ID, Sub string
			Box     []byte
		}
		rows, err := tx.Query(ctx, `select id, coalesce(apple_sub, ''), data_key from users for update`)
		if err != nil {
			return err
		}
		people, err := pgx.CollectRows(rows, pgx.RowToStructByPos[row])
		if err != nil {
			return err
		}
		accounts := 0
		for _, p := range people {
			if _, err := s.cfg.unwrap(p.Box, aboutKey(p.ID, p.Sub)); err == nil {
				continue
			}
			key, err := s.cfg.unwrap(p.Box, "data:"+p.ID)
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `update users set data_key = $2 where id = $1`, p.ID, s.cfg.wrap(key, aboutKey(p.ID, p.Sub))); err != nil {
				return err
			}
			accounts++
		}
		if rows, err = tx.Query(ctx, `select user_id, '', token_hash from sessions where owner is null for update`); err != nil {
			return err
		}
		sessions, err := pgx.CollectRows(rows, pgx.RowToStructByPos[row])
		if err != nil {
			return err
		}
		for _, x := range sessions {
			if _, err := tx.Exec(ctx, `update sessions set owner = $2 where token_hash = $1`, x.Box, s.cfg.owner(x.Box, x.ID)); err != nil {
				return err
			}
		}
		s.log.Info("tied to their owner", "accounts", accounts, "sign_ins", len(sessions), "accounts_in_all", len(people))
		return nil
	})
}
