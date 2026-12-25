package nines

import (
	"io/fs"
	"regexp"
	"testing"
)

// The version before has to keep working after the database is updated, or going back to it wouldn't help.
func TestMigrationsOnlyAdd(t *testing.T) {
	breaks := regexp.MustCompile(`(?i)\b(drop|rename|truncate|delete\s+from|alter\s+column|set\s+not\s+null)\b`)
	// A new column the old version doesn't know about can't be required, unless it has a default.
	column := regexp.MustCompile(`(?i)add\s+column[^,;]*`)
	required := regexp.MustCompile(`(?i)not\s+null`)
	filled := regexp.MustCompile(`(?i)\bdefault\b`)
	comments := regexp.MustCompile(`--[^\n]*`)
	files, err := fs.Glob(migrations, "migrations/*.sql")
	must(t, err)
	if len(files) == 0 {
		t.Fatal("no migrations")
	}
	for _, f := range files {
		b, err := fs.ReadFile(migrations, f)
		must(t, err)
		sql := comments.ReplaceAllString(string(b), "")
		if m := breaks.FindString(sql); m != "" {
			t.Errorf("%s: %q could break the version before", f, m)
		}
		for _, c := range column.FindAllString(sql, -1) {
			if required.MatchString(c) && !filled.MatchString(c) {
				t.Errorf("%s: %q needs a default", f, c)
			}
		}
	}
}
