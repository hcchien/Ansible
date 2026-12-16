package trustedchain

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"os"
	"os/exec"
	"testing"
	"time"
)

func TestRelayProjection(t *testing.T) {
	if os.Getenv("CV_RELAY") != "1" {
		t.Skip("requires Elixir and Relay test dependencies")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "elixir", "-pa", "ansible_relay/phoenix/_build/test/lib/jason/ebin", "-r", "ansible_relay/phoenix/lib/ansible_relay/community_badge.ex", "tools/trusted_chain/relay_flow.exs")
	cmd.Dir = "../../../.."
	input, err := cmd.StdinPipe()
	check(t, err == nil)
	defer input.Close()
	output, err := cmd.StdoutPipe()
	check(t, err == nil)
	check(t, cmd.Start() == nil)
	l := newLab()
	h, w, _ := l.issue(t)
	did := l.people[h].DID
	encoder := json.NewEncoder(input)
	check(t, encoder.Encode(map[string]any{"key": l.signer.Public().(ed25519.PublicKey), "now": l.now, "did": did}) == nil)
	scan := bufio.NewScanner(output)
	var prior [][]byte
	for step := 0; step < 4; step++ {
		check(t, scan.Scan())
		if step == 1 {
			check(t, l.call(h, command{Action: "visibility", Version: l.get(h).Version, Public: true}).Public)
		}
		if step == 2 {
			check(t, l.call(w, command{Action: "withdraw", Target: l.get(w).Receipts[0]}).Error == "")
		}
		if step == 3 {
			check(t, encoder.Encode(prior) == nil)
			continue
		}
		raw, sig, err := l.status(ctx, did, scan.Text())
		check(t, err == nil)
		pair := [][]byte{raw, sig}
		if step == 1 {
			prior = pair
		}
		check(t, encoder.Encode(pair) == nil)
	}
	check(t, scan.Scan() && scan.Text() == "verified")
	check(t, cmd.Wait() == nil)
}
