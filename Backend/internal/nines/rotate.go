package nines

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/url"
	"path"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// The secrets that hold the addresses of the database, each with its own login.
const ownerSecret = "DATABASE_URL"

var loginSecrets = []struct{ role, secret string }{{"nines_server", "SERVER_DATABASE_URL"}, {"nines_admin", "ADMIN_DATABASE_URL"}}

// Rotate gives the server, the admin page and the owner new passwords. A service moves to its other login, which gets the
// new password first. The one it had keeps working until the next time, so nothing is cut off, also when this stops halfway.
func Rotate(ctx context.Context, db *pgxpool.Pool, cfg Config, v *Vault, log *slog.Logger) error {
	owner, err := url.Parse(cfg.DatabaseURL)
	if err != nil || owner.User == nil {
		return errors.New("DATABASE_URL has to look like postgres://name:password@host/database")
	}
	c, err := db.Acquire(ctx)
	if err != nil {
		return err
	}
	defer c.Release()
	var mine bool
	if err := c.QueryRow(ctx, `select pg_try_advisory_lock(99998)`).Scan(&mine); err != nil || !mine {
		return err // someone else is at it
	}
	defer c.Exec(context.WithoutCancel(ctx), `select pg_advisory_unlock(99998)`)

	// change sets a password and only returns once it works.
	change := func(login, password string) (string, error) {
		// Statements like this one can't take parameters. The password is base64, so there's nothing in it to escape.
		if _, err := c.Exec(ctx, `alter role `+pgx.Identifier{login}.Sanitize()+` password '`+password+`'`); err != nil {
			return "", err
		}
		u := *owner
		u.User = url.UserPassword(login, password)
		return u.String(), answers(ctx, u.String(), cfg.Env == "production")
	}
	first := false
	for _, l := range loginSecrets {
		now, err := v.read(ctx, l.secret)
		if err != nil {
			return err
		}
		first = first || now == ""
		login := l.role + "_a"
		if u, err := url.Parse(now); err == nil && u.User != nil && u.User.Username() == login {
			login = l.role + "_b"
		}
		address, err := change(login, newPassword())
		if err != nil {
			return fmt.Errorf("%s: %w", login, err)
		}
		if err := v.add(ctx, l.secret, address); err != nil {
			return err
		}
		log.Info("new password", "login", login)
		if err := v.tidy(ctx, l.secret); err != nil {
			return err
		}
	}
	if first {
		return nil // the services may still be signing in as the owner
	}
	// The owner has only one login, so if the new password can't be kept, the old one comes back.
	name := owner.User.Username()
	old, _ := owner.User.Password()
	address, err := change(name, newPassword())
	if err == nil {
		err = v.add(ctx, ownerSecret, address)
	}
	if err != nil {
		_, undo := c.Exec(context.WithoutCancel(ctx), `alter role `+pgx.Identifier{name}.Sanitize()+` password '`+strings.ReplaceAll(old, "'", "''")+`'`)
		return errors.Join(fmt.Errorf("%s: %w", name, err), undo)
	}
	log.Info("new password", "login", name)
	return v.tidy(ctx, ownerSecret)
}

func newPassword() string { return base64.RawURLEncoding.EncodeToString(randomBytes(32)) }

// answers waits until the database lets this address in. The host can take a moment to hear of a new password.
func answers(ctx context.Context, address string, checked bool) error {
	db, err := Connect(ctx, address, "", checked)
	if err != nil {
		return err
	}
	defer db.Close()
	for range 15 {
		if err = db.Ping(ctx); err == nil || ctx.Err() != nil {
			return err
		}
		time.Sleep(2 * time.Second)
	}
	return err
}

// Vault is Google's Secret Manager, reached as whoever the job runs as.
type Vault struct{ API, Metadata string }

var GoogleVault = &Vault{API: "https://secretmanager.googleapis.com/v1", Metadata: "http://metadata.google.internal/computeMetadata/v1"}

var errNoSecret = errors.New("no such secret, or nothing in it yet")

func (v *Vault) ask(ctx context.Context, method, what string, in, out any) error {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	get := func(name string) (*http.Response, error) {
		r, err := http.NewRequestWithContext(ctx, "GET", v.Metadata+name, nil)
		if err != nil {
			return nil, err
		}
		r.Header.Set("Metadata-Flavor", "Google")
		return http.DefaultClient.Do(r)
	}
	var token struct {
		Value string `json:"access_token"`
	}
	res, err := get("/instance/service-accounts/default/token")
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if err := json.NewDecoder(res.Body).Decode(&token); err != nil {
		return err
	}
	var project bytes.Buffer
	if res, err = get("/project/project-id"); err != nil {
		return err
	}
	defer res.Body.Close()
	if _, err := project.ReadFrom(res.Body); err != nil {
		return err
	}
	var body bytes.Buffer
	if in != nil {
		if err := json.NewEncoder(&body).Encode(in); err != nil {
			return err
		}
	}
	r, err := http.NewRequestWithContext(ctx, method, v.API+"/projects/"+project.String()+"/secrets/"+what, &body)
	if err != nil {
		return err
	}
	r.Header.Set("authorization", "Bearer "+token.Value)
	r.Header.Set("content-type", "application/json")
	if res, err = http.DefaultClient.Do(r); err != nil {
		return err
	}
	defer res.Body.Close()
	switch res.StatusCode {
	case 200:
		return json.NewDecoder(res.Body).Decode(out)
	case 404:
		return errNoSecret
	}
	return fmt.Errorf("Secret Manager said %d to %s", res.StatusCode, what)
}

type payload struct {
	Payload struct {
		Data []byte `json:"data"`
	} `json:"payload"`
}

// read is the newest version, or nothing if there's none yet.
func (v *Vault) read(ctx context.Context, name string) (string, error) {
	var p payload
	err := v.ask(ctx, "GET", name+"/versions/latest:access", nil, &p)
	if errors.Is(err, errNoSecret) {
		return "", nil
	}
	return string(p.Payload.Data), err
}

// add saves a new version, which becomes the newest.
func (v *Vault) add(ctx context.Context, name, value string) error {
	var p payload
	p.Payload.Data = []byte(value)
	return v.ask(ctx, "POST", name+":addVersion", p, &struct{}{})
}

// tidy keeps the newest two versions. The passwords in the others have been replaced.
func (v *Vault) tidy(ctx context.Context, name string) error {
	var all struct{ Versions []struct{ Name string } }
	if err := v.ask(ctx, "GET", name+"/versions?filter=state:ENABLED", nil, &all); err != nil {
		return err
	}
	var ns []int
	for _, version := range all.Versions {
		n, err := strconv.Atoi(path.Base(version.Name))
		if err != nil {
			return err
		}
		ns = append(ns, n)
	}
	slices.Sort(ns)
	for _, n := range ns[:max(0, len(ns)-2)] {
		if err := v.ask(ctx, "POST", fmt.Sprintf("%s/versions/%d:destroy", name, n), struct{}{}, &struct{}{}); err != nil {
			return err
		}
	}
	return nil
}
