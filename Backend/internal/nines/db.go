package nines

import (
	"context"
	"crypto/tls"
	"embed"
	"fmt"
	"io/fs"
	"os"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed migrations/*.sql
var migrations embed.FS

//go:embed grants.sql
var grants string

// Connect opens the database. With checked on, it only talks to a server that can prove its name, whatever the address says:
// sslmode=require, which hosts hand out, encrypts without looking at who answers. Only sslmode=disable, for a private
// network, gets around it. With a file, each new connection takes its login from there, so it can change while this runs.
func Connect(ctx context.Context, url, file string, checked bool) (*pgxpool.Pool, error) {
	c, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, fmt.Errorf("DATABASE_URL: %w", err)
	}
	if cc := c.ConnConfig; checked && (cc.TLSConfig != nil || len(cc.Fallbacks) > 0) {
		cc.TLSConfig, cc.Fallbacks = &tls.Config{ServerName: cc.Host, MinVersion: tls.VersionTLS12}, nil
	}
	if file != "" {
		c.BeforeConnect = func(_ context.Context, cc *pgx.ConnConfig) error {
			// When it can't be read, the login from the start most likely still works.
			if b, err := os.ReadFile(file); err == nil {
				if now, err := pgx.ParseConfig(strings.TrimSpace(string(b))); err == nil {
					cc.User, cc.Password = now.User, now.Password
				}
			}
			return nil
		}
	}
	c.MaxConnLifetime = 30 * time.Minute
	c.MaxConnIdleTime = 5 * time.Minute
	c.ConnConfig.RuntimeParams["statement_timeout"] = "15000"
	c.ConnConfig.RuntimeParams["idle_in_transaction_session_timeout"] = "30000"
	return pgxpool.NewWithConfig(ctx, c)
}

// Migrate runs what hasn't run yet, then says who may do what. Safe to start from several machines at once.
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
		if _, err := tx.Exec(ctx, grants); err != nil {
			return fmt.Errorf("grants.sql: %w", err)
		}
		return nil
	})
}
