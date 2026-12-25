package nines

import (
	"embed"
	"html/template"
	"net/http"
)

//go:embed web/*.html
var web embed.FS

// The date on the privacy and terms pages. Change it with their text.
const legalDate = "December 25, 2026"

func (s *Server) pages(open func(string, handler)) {
	t := template.Must(template.ParseFS(web, "web/*.html"))
	for path, p := range map[string][2]string{
		"/{$}": {"home.html", "Reliability coach"}, "/privacy": {"privacy.html", "Privacy"}, "/terms": {"terms.html", "Terms"}, "/support": {"support.html", "Support"},
		"/billing/done": {"done.html", "Done"}, "/billing/cancelled": {"cancelled.html", "No plan yet"},
	} {
		open("GET "+path, func(w http.ResponseWriter, r *http.Request) error {
			w.Header().Set("content-type", "text/html; charset=utf-8")
			w.Header().Set("content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
			w.Header().Set("referrer-policy", "no-referrer")
			return t.ExecuteTemplate(w, p[0], map[string]string{"Title": p[1], "Email": s.cfg.SupportEmail, "Legal": s.cfg.LegalName, "Date": legalDate})
		})
	}
}
