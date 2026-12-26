// Command nines runs the server. `nines migrate` updates the database and stops, `nines newkey` makes a master key.
// `nines chores` does one round of the background work, for hosts where nothing runs between requests.
// `nines look` lets the coach look in on everyone who's due, and text first. Run it every 30 minutes.
// `nines rotate` gives everyone who signs in to the database a new password, on Google Cloud. Run it every week.
// `nines hello <user id>` sends that person's phone a test notification.
// `nines admin` serves the admin page, which must have a login in front of it.
package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"os"
	"os/signal"
	"syscall"

	"github.com/maruthgoyal/nines/Backend/internal/nines"
)

func main() {
	if err := run(); err != nil {
		nines.NewLogger(os.Stderr, onCloudRun()).Error("stopped", "error", err.Error())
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

	cfg, err := nines.LoadConfig(command, nil)
	if err != nil {
		return err
	}
	log := nines.NewLogger(os.Stdout, onCloudRun()).With("version", cfg.Version)
	stop, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer cancel()

	db, err := nines.Connect(stop, cfg.DatabaseURL, cfg.DatabaseFile, cfg.Env == "production")
	if err != nil {
		return err
	}
	defer db.Close()

	switch command {
	case "migrate":
		return nines.Migrate(stop, db)
	case "rotate":
		return nines.Rotate(stop, db, cfg, nines.GoogleVault, log)
	case "chores":
		return nines.New(cfg, db, log).Chores(stop)
	case "look":
		return nines.New(cfg, db, log).Look(stop)
	case "hello":
		if len(os.Args) != 3 {
			return fmt.Errorf("say who to: nines hello <user id>")
		}
		return nines.New(cfg, db, log).Hello(stop, os.Args[2])
	case "admin":
		return nines.New(cfg, db, log).ServeAdmin(stop)
	case "serve":
		return nines.New(cfg, db, log).Serve(stop)
	default:
		return fmt.Errorf("no command called %s", command)
	}
}

// A service there has one of these names set, a job the other.
func onCloudRun() bool { return os.Getenv("K_SERVICE") != "" || os.Getenv("CLOUD_RUN_JOB") != "" }
