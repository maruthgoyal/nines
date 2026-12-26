package nines

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"
)

// safe stands in for Google's Secret Manager.
type safe struct {
	versions map[string][]string // an empty one is destroyed
	full     string              // the secret that can't be added to
}

func (s *safe) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	what, action, _ := strings.Cut(strings.TrimPrefix(r.URL.Path, "/projects/p/secrets/"), ":")
	name, version, _ := strings.Cut(what, "/versions")
	have := s.versions[name]
	var out any = map[string]any{}
	switch {
	case r.URL.Path == "/instance/service-accounts/default/token":
		out = map[string]string{"access_token": "t"}
	case r.URL.Path == "/project/project-id":
		w.Write([]byte("p"))
		return
	case r.Header.Get("authorization") != "Bearer t" || (action == "addVersion" && name == s.full):
		w.WriteHeader(403)
	case action == "access" && len(have) == 0:
		w.WriteHeader(404)
	case action == "access":
		out = map[string]any{"payload": map[string]string{"data": base64.StdEncoding.EncodeToString([]byte(have[len(have)-1]))}}
	case action == "addVersion":
		var p payload
		json.NewDecoder(r.Body).Decode(&p)
		s.versions[name] = append(have, string(p.Payload.Data))
	case action == "destroy":
		n, _ := strconv.Atoi(strings.TrimPrefix(version, "/"))
		have[n-1] = ""
	default:
		var list []map[string]string
		for i, v := range have {
			if v != "" {
				list = append(list, map[string]string{"name": "projects/1/secrets/" + name + "/versions/" + strconv.Itoa(i+1)})
			}
		}
		out = map[string]any{"versions": list}
	}
	json.NewEncoder(w).Encode(out)
}

func TestNewPasswordsNeverLockAnyoneOut(t *testing.T) {
	w := newWorld(t)
	ctx := context.Background()
	// An owner like the host's: it may make logins, but isn't all-powerful.
	name, first := "t_"+hex.EncodeToString(randomBytes(8)), newPassword()
	_, err := w.owner.Exec(ctx, `create role `+name+` login createrole password '`+first+`'; grant nines_server_a, nines_server_b, nines_admin_a, nines_admin_b to `+name+` with admin option`)
	must(t, err)
	t.Cleanup(func() { w.owner.Exec(ctx, `drop role `+name) })
	u, err := url.Parse(os.Getenv("TEST_DATABASE_URL"))
	must(t, err)
	u.User, u.Path = url.UserPassword(name, first), w.owner.Config().ConnConfig.Database
	s := &safe{versions: map[string][]string{ownerSecret: {u.String()}}}
	google := httptest.NewServer(s)
	defer google.Close()
	newest := func(secret string) string { v := s.versions[secret]; return v[len(v)-1] }
	who := func(address string) string {
		t.Helper()
		c, err := pgx.Connect(ctx, address)
		must(t, err)
		defer c.Close(ctx)
		var name string
		must(t, c.QueryRow(ctx, `select current_user`).Scan(&name))
		return name
	}
	rotate := func() error {
		cfg := Config{Env: "development", DatabaseURL: newest(ownerSecret)}
		db, err := Connect(ctx, cfg.DatabaseURL, "", false)
		must(t, err)
		defer db.Close()
		return Rotate(ctx, db, cfg, &Vault{google.URL, google.URL}, w.s.log)
	}

	must(t, rotate())
	want(t, "a login of its own", who(newest("SERVER_DATABASE_URL"))+" "+who(newest("ADMIN_DATABASE_URL")), "nines_server_a nines_admin_a")
	want(t, "the owner waits until nobody needs it", newest(ownerSecret), u.String())

	// The server, reading its login from a file, as on Cloud Run.
	file := filepath.Join(t.TempDir(), "url")
	put := func() { must(t, os.WriteFile(file, []byte(newest("SERVER_DATABASE_URL")+"\n"), 0o600)) }
	put()
	cfg, err := LoadConfig("migrate", func(k string) string {
		return map[string]string{"PUBLIC_URL": "https://nines.test", "SUPPORT_EMAIL": "x", "LEGAL_NAME": "x", "DATABASE_URL_FILE": file}[k]
	})
	must(t, err)
	db, err := Connect(ctx, cfg.DatabaseURL, cfg.DatabaseFile, false)
	must(t, err)
	defer db.Close()
	in := func() (name string) {
		must(t, db.QueryRow(ctx, `select current_user`).Scan(&name))
		return name
	}
	before := newest("SERVER_DATABASE_URL")
	must(t, rotate())
	db.Reset()
	want(t, "the old login still works", in()+" "+who(before), "nines_server_a nines_server_a")
	put()
	db.Reset()
	want(t, "and the new one is picked up", in(), "nines_server_b")
	want(t, "the owner too", newest(ownerSecret) != u.String() && who(newest(ownerSecret)) == name, true)
	must(t, rotate())
	put()
	db.Reset()
	want(t, "back and forth", in(), "nines_server_a")
	want(t, "used passwords are gone", s.versions["SERVER_DATABASE_URL"][0], "")
	want(t, "but not the one before", s.versions["SERVER_DATABASE_URL"][1] != "", true)

	s.full = ownerSecret
	if rotate() == nil {
		t.Error("didn't say that the owner's password couldn't be kept")
	}
	want(t, "the owner's old password is back", who(newest(ownerSecret)), name)
	if strings.Contains(w.logs.String(), "postgres://") {
		t.Error("an address is in the logs")
	}
}

func TestEachServiceCanOnlyDoItsJob(t *testing.T) {
	w := newWorld(t)
	for role, refused := range map[string][]string{
		"nines_server": {`drop table users`, `alter table users add column x int`, `create table x ()`, `select * from migrations`, `truncate users`, `create role x`, `alter role nines_admin_a password 'x'`},
		"nines_admin": {`select data_key from users`, `select apple_sub from users`, `select apple_refresh_token from users`, `select * from records`, `select token_hash from sessions`, `select payload from jobs`,
			`select token from nudges`, `insert into sessions (token_hash, user_id, expires_at) values ('', gen_random_uuid(), now())`, `update sessions set user_id = null`, `update users set apple_sub = ''`, `delete from users`, `delete from admin_log`},
	} {
		db := w.as(role)
		for _, q := range refused {
			if _, err := db.Exec(context.Background(), q); err == nil || !strings.Contains(err.Error(), "42501") {
				t.Errorf("%s: %s: %v", role, q, err)
			}
		}
	}
}
