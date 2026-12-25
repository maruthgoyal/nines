// Command nines runs the server. `nines migrate` updates the database and stops, `nines newkey` makes a master key.
package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"github.com/maruthgoyal/nines/Backend/internal/nines"
)

func main() {
	if err := run(); err != nil {
		slog.New(slog.NewJSONHandler(os.Stderr, nil)).Error("stopped", "error", err.Error())
		os.Exit(1)
	}
}

func run() error {
	command := "serve"
	if len(os.Args) > 1 {
		command = os.Args[1]
	}
	if command == "newkey" {
		b := make([]byte, 32)
		rand.Read(b)
		fmt.Println("1:" + base64.StdEncoding.EncodeToString(b))
		return nil
	}

	cfg, err := nines.LoadConfig(nil)
	if err != nil {
		return err
	}
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil)).With("version", cfg.Version)
	stop, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer cancel()

	db, err := nines.Connect(stop, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer db.Close()

	switch command {
	case "migrate":
		return nines.Migrate(stop, db)
	case "serve":
	default:
		return fmt.Errorf("no command called %s", command)
	}

	s := nines.New(cfg, db, log)
	api := &http.Server{Addr: cfg.Addr, Handler: s.Handler(), ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 60 * time.Second, IdleTimeout: 2 * time.Minute, MaxHeaderBytes: 32 << 10}
	metrics := &http.Server{Addr: cfg.MetricsAddr, Handler: s.Metrics(), ReadHeaderTimeout: 10 * time.Second}

	var working sync.WaitGroup
	working.Go(func() { s.Work(stop) })
	failed := make(chan error, 2)
	for _, h := range []*http.Server{api, metrics} {
		go func() {
			if err := h.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
				failed <- err
			}
		}()
	}
	log.Info("listening", "addr", cfg.Addr, "env", cfg.Env)

	select {
	case err = <-failed:
		cancel()
	case <-stop.Done():
		// Let replies that are being written finish. The host has to allow this much time too.
		log.Info("finishing up")
		wait, done := context.WithTimeout(context.Background(), 4*time.Minute)
		defer done()
		if err = api.Shutdown(wait); err != nil {
			log.Warn("some replies were cut off", "error", err.Error())
			err = nil
		}
	}
	metrics.Close()
	working.Wait()
	return err
}
