package nines

import (
	"bytes"
	"encoding/json"
	"flag"
	"maps"
	"os"
	"slices"
	"testing"
	"time"
)

var update = flag.Bool("update", false, "write the contract file again")

const contractFile = "../../../Tests/Fixtures/contract.json"

// The app's tests read the same file, so neither side can change what they say to each other alone.
func TestContractWithTheApp(t *testing.T) {
	until, resets := time.Date(2027, 1, 24, 5, 48, 43, 0, time.UTC), time.Date(2027, 1, 1, 0, 0, 0, 0, time.UTC)
	kinds := slices.Sorted(maps.Keys(syncedKinds))
	c := map[string]any{
		"new":  signInResponse{"nines_x", account{ID: "3f6c1d1e-0000-4000-8000-000000000001", Plan: plan{Source: "trial"}}},
		"paid": account{ID: "3f6c1d1e-0000-4000-8000-000000000001", Email: "sam@example.com", Plan: plan{Source: "apple", Product: "com.maruthgoyal.nines.yearly", ValidUntil: &until, Renews: true}, Usage: usage{Used: .25, ResetsAt: &resets}, Consented: true, Rev: 12},
		"pull": map[string]any{"changes": []record{{Kind: "chat", Key: "a", Order: 1.5, Payload: json.RawMessage(`{"text":"hi <3"}`), Rev: 11}, {Kind: "food", Key: "b", Rev: 12}}, "rev": 12, "more": false},
		"messages": map[string]any{
			"fields": slices.Sorted(maps.Keys(allowedFields)), "betas": slices.Sorted(maps.Keys(allowedBetas)), "max_tokens": mostTokens, "models": []string{"claude-opus-5-6"},
		},
		"away": map[string]any{
			"letter": letter{Used: resets, Zone: "Europe/Berlin", Wanted: true, Model: "claude-opus-5-6", Effort: "medium", Version: "2023-06-01", Betas: "x", System: "x", Context: "x", Push: &pushAddress{"ab", true, "message.caf"}, Have: []string{"away1"}},
			"answer": map[string]any{"push": true, "texts": []awayText{{"away1", resets, "Hey", "Shorten it"}, {ID: "away2", At: resets, Text: "Hi"}}},
		},
		"synced_kinds": kinds, "most_changes": mostChanges, "most_record": mostRecord,
		"products": []string{"com.maruthgoyal.nines.monthly", "com.maruthgoyal.nines.yearly"},
	}
	b, err := json.MarshalIndent(c, "", "  ")
	must(t, err)
	b = append(b, '\n')
	if *update {
		must(t, os.WriteFile(contractFile, b, 0o644))
	}
	was, err := os.ReadFile(contractFile)
	must(t, err)
	if !bytes.Equal(was, b) {
		t.Error("The app would no longer understand this. If the app changes too, run: go test ./internal/nines -run Contract -update")
	}
}
