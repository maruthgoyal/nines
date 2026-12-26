package nines

import (
	"context"
	"testing"
)

func TestOldAccountsAreTiedToTheirOwner(t *testing.T) {
	w := newWorld(t)
	p := w.person("ana")
	ctx := context.Background()
	want(t, "saved", w.send("POST", "/v1/sync/push", p.token, `{"changes":[{"kind":"food","key":"1","payload":{"a":1}}]}`, nil).status, 200)
	key, err := w.s.dataKey(ctx, p.id)
	must(t, err)
	w.sql(`update users set data_key = $1`, w.s.cfg.wrap(key, "data:"+p.id))
	w.sql(`update sessions set owner = null`)
	pull := func() string { return w.send("GET", "/v1/sync/pull?since=0", p.token, nil, nil).body }
	before := pull()
	has(t, "before", before, `"a":1`)
	for range 2 {
		must(t, w.s.bind(ctx))
		want(t, "after", pull(), before)
	}
	has(t, "counts", w.logs.String(), `"accounts":1,"sign_ins":1,"accounts_in_all":1`)
	has(t, "once", w.logs.String(), `"accounts":0,"sign_ins":0,"accounts_in_all":1`)
}
