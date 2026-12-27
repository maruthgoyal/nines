package nines

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"net"
	"net/http"
	"sync"
	"time"
)

// NewLogger writes one JSON line for each thing that happens. On Cloud Run the lines use the names Google's logs look for.
func NewLogger(w io.Writer, serverless bool) *slog.Logger {
	if !serverless {
		return slog.New(slog.NewJSONHandler(w, nil))
	}
	return slog.New(slog.NewJSONHandler(w, &slog.HandlerOptions{ReplaceAttr: func(groups []string, a slog.Attr) slog.Attr {
		switch {
		case len(groups) > 0:
		case a.Key == slog.MessageKey:
			a.Key = "message"
		case a.Key == slog.LevelKey:
			a.Key = "severity"
			if a.Value.Any() == slog.LevelWarn {
				a.Value = slog.StringValue("WARNING")
			}
		}
		return a
	}}))
}

// Serve answers until told to stop. Replies being written then get some time to finish. Whatever is left is cut off,
// with enough time to count what it cost.
func (s *Server) Serve(stop context.Context) error {
	finish, count := 4*time.Minute, 10*time.Second
	if s.cfg.Serverless {
		finish, count = 6*time.Second, 3*time.Second // Cloud Run allows 10 seconds
	}
	l, err := net.Listen("tcp", s.cfg.Addr)
	if err != nil {
		return err
	}
	return s.serve(stop, l, finish, count)
}

// smallRead is how long a request may take to arrive. Those that carry photos or a backup get longer, see room.read.
const smallRead = 15 * time.Second

func (s *Server) serve(stop context.Context, l net.Listener, finish, count time.Duration) error {
	stop, cancel := context.WithCancel(stop)
	defer cancel()
	requests, cutOff := context.WithCancel(context.Background())
	defer cutOff()
	s.life = requests
	api := &http.Server{Handler: s.Handler(), ReadHeaderTimeout: 10 * time.Second, ReadTimeout: smallRead, IdleTimeout: 2 * time.Minute, MaxHeaderBytes: 32 << 10,
		BaseContext: func(net.Listener) context.Context { return requests }}
	failed := make(chan error, 2)
	go func() { failed <- api.Serve(l) }()

	var working sync.WaitGroup
	if !s.cfg.Serverless {
		metrics := &http.Server{Addr: s.cfg.MetricsAddr, Handler: s.Metrics(), ReadHeaderTimeout: 10 * time.Second}
		defer metrics.Close()
		go func() {
			if err := metrics.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
				failed <- err
			}
		}()
		working.Go(func() { s.Work(stop) })
	}
	s.log.Info("listening", "addr", l.Addr().String(), "env", s.cfg.Env, "serverless", s.cfg.Serverless)

	select {
	case err := <-failed:
		cancel()
		working.Wait()
		return err
	case <-stop.Done():
	}
	s.log.Info("finishing up")
	shutdown := func(d time.Duration) error {
		wait, done := context.WithTimeout(context.Background(), d)
		defer done()
		return api.Shutdown(wait)
	}
	if shutdown(finish) != nil {
		s.log.Warn("some replies were cut off")
		cutOff()
		if shutdown(count) != nil {
			s.log.Error("stopped before every reply was counted")
		}
	}
	working.Wait()
	return nil
}

// ServeAdmin runs the admin page until told to stop.
func (s *Server) ServeAdmin(stop context.Context) error {
	web := &http.Server{Addr: s.cfg.Addr, Handler: s.Admin(), ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second, IdleTimeout: 2 * time.Minute}
	failed := make(chan error, 1)
	go func() { failed <- web.ListenAndServe() }()
	s.log.Info("admin page listening", "addr", s.cfg.Addr, "env", s.cfg.Env)
	select {
	case err := <-failed:
		return err
	case <-stop.Done():
	}
	wait, done := context.WithTimeout(context.Background(), 6*time.Second)
	defer done()
	return web.Shutdown(wait)
}
