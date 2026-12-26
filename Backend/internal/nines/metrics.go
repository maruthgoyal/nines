package nines

import (
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/collectors"
)

type metrics struct {
	reg          *prometheus.Registry
	requests     *prometheus.CounterVec
	seconds      *prometheus.HistogramVec
	inFlight     prometheus.Gauge
	signIns      *prometheus.CounterVec
	claude       *prometheus.CounterVec
	firstByte    prometheus.Histogram
	claudeTokens *prometheus.CounterVec
	claudeCost   prometheus.Counter
	turnedAway   *prometheus.CounterVec
	webhooks     *prometheus.CounterVec
	jobs         *prometheus.CounterVec
	crashes      *prometheus.CounterVec
	jobsWaiting  prometheus.Gauge
	oldestJob    prometheus.Gauge
	subscribers  prometheus.Gauge
	trialCost    prometheus.Counter
	signals      *prometheus.CounterVec
	suspects     prometheus.Gauge
	voice        *prometheus.CounterVec
	voiceCost    prometheus.Counter
	voiceFirst   prometheus.Histogram
}

func newMetrics(db *pgxpool.Pool) *metrics {
	reg := prometheus.NewRegistry()
	count := func(name, help string, labels ...string) *prometheus.CounterVec {
		c := prometheus.NewCounterVec(prometheus.CounterOpts{Name: "nines_" + name, Help: help}, labels)
		reg.MustRegister(c)
		return c
	}
	gauge := func(name, help string, labels ...string) *prometheus.GaugeVec {
		g := prometheus.NewGaugeVec(prometheus.GaugeOpts{Name: "nines_" + name, Help: help}, labels)
		reg.MustRegister(g)
		return g
	}
	m := &metrics{
		reg:          reg,
		requests:     count("http_requests_total", "Requests answered.", "route", "status"),
		signIns:      count("sign_ins_total", "Sign-ins by outcome.", "outcome"),
		claude:       count("claude_requests_total", "Coach replies by outcome.", "outcome"),
		claudeTokens: count("claude_tokens_total", "Tokens by kind.", "kind"),
		claudeCost:   count("claude_cost_usd_total", "What Claude costs, by list price.").WithLabelValues(),
		turnedAway:   count("coach_refusals_total", "Coach requests turned away before Claude.", "reason"),
		webhooks:     count("webhooks_total", "News from Apple.", "source", "outcome"),
		jobs:         count("jobs_total", "Background jobs by outcome.", "kind", "outcome"),
		crashes:      count("app_crashes_total", "Crash reports from phones.", "app_version"),
		trialCost:    count("trial_cost_usd_total", "What free trials cost, by list price.").WithLabelValues(),
		voice:        count("voice_lines_total", "Lines said out loud, by outcome.", "outcome"),
		voiceCost:    count("voice_cost_usd_total", "What ElevenLabs costs, by list price.").WithLabelValues(),
		signals:      count("signals_total", "Things that may point to abuse.", "kind"),
		suspects:     gauge("suspects", "People worth a look that nobody has looked at.").WithLabelValues(),
		inFlight:     gauge("claude_in_flight", "Replies being written now.").WithLabelValues(),
		jobsWaiting:  gauge("jobs_waiting", "Jobs not done yet.").WithLabelValues(),
		oldestJob:    gauge("jobs_oldest_seconds", "Age of the oldest job not done yet.").WithLabelValues(),
		subscribers:  gauge("subscribers", "People with a working plan.").WithLabelValues(),
		seconds: prometheus.NewHistogramVec(prometheus.HistogramOpts{Name: "nines_http_seconds", Help: "Time to answer, except coach replies.",
			Buckets: []float64{.005, .01, .025, .05, .1, .25, .5, 1, 2.5, 5, 10}}, []string{"route"}),
		firstByte: prometheus.NewHistogram(prometheus.HistogramOpts{Name: "nines_claude_first_byte_seconds", Help: "Time until Claude starts answering.",
			Buckets: []float64{.25, .5, 1, 2, 4, 8, 15, 30, 60}}),
	}
	m.voiceFirst = prometheus.NewHistogram(prometheus.HistogramOpts{Name: "nines_voice_first_sound_seconds", Help: "Time until ElevenLabs sends the first sound.",
		Buckets: []float64{.1, .2, .3, .5, .75, 1, 1.5, 3, 10}})
	reg.MustRegister(m.seconds, m.firstByte, m.voiceFirst, collectors.NewGoCollector(), collectors.NewProcessCollector(collectors.ProcessCollectorOpts{}))
	pool := func(name, help string, read func(*pgxpool.Stat) float64) {
		reg.MustRegister(prometheus.NewGaugeFunc(prometheus.GaugeOpts{Name: "nines_db_" + name, Help: help}, func() float64 { return read(db.Stat()) }))
	}
	pool("connections_used", "Database connections in use.", func(s *pgxpool.Stat) float64 { return float64(s.AcquiredConns()) })
	pool("connections_max", "Most connections allowed.", func(s *pgxpool.Stat) float64 { return float64(s.MaxConns()) })
	pool("waits", "Times a request had to wait for a connection.", func(s *pgxpool.Stat) float64 { return float64(s.EmptyAcquireCount()) })
	return m
}
