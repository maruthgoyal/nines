package nines

import (
	"context"
	"crypto/tls"
	"embed"
	"fmt"
	"io/fs"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed migrations/*.sql
var migrations embed.FS

// Connect opens the database. With checked on, it only talks to a server that can prove its name, whatever the address says:
// sslmode=require, which hosts hand out, encrypts without looking at who answers. Only sslmode=disable, for a private
// network, gets around it.
func Connect(ctx context.Context, url string, checked bool) (*pgxpool.Pool, error) {
	c, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, fmt.Errorf("DATABASE_URL: %w", err)
	}
	if cc := c.ConnConfig; checked && (cc.TLSConfig != nil || len(cc.Fallbacks) > 0) {
		cc.TLSConfig, cc.Fallbacks = &tls.Config{ServerName: cc.Host, MinVersion: tls.VersionTLS12}, nil
	}
	c.MaxConnLifetime = 30 * time.Minute
	c.MaxConnIdleTime = 5 * time.Minute
	c.ConnConfig.RuntimeParams["statement_timeout"] = "15000"
	c.ConnConfig.RuntimeParams["idle_in_transaction_session_timeout"] = "30000"
	return pgxpool.NewWithConfig(ctx, c)
}

// Migrate runs what hasn't run yet. Safe to start from several machines at once.
func Migrate(ctx context.Context, db *pgxpool.Pool) error {
	files, err := fs.Glob(migrations, "migrations/*.sql")
	if err != nil {
		return err
	}
	sort.Strings(files)
	return pgx.BeginFunc(ctx, db, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `select pg_advisory_xact_lock(99999)`); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `create table if not exists migrations (name text primary key, at timestamptz not null default now())`); err != nil {
			return err
		}
		for _, f := range files {
			t, err := tx.Exec(ctx, `insert into migrations (name) values ($1) on conflict do nothing`, f)
			if err != nil {
				return err
			}
			if t.RowsAffected() == 0 {
				continue
			}
			sql, err := migrations.ReadFile(f)
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, string(sql)); err != nil {
				return fmt.Errorf("%s: %w", f, err)
			}
		}
		return nil
	})
}
