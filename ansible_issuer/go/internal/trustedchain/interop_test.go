package trustedchain

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http/httptest"
	"os"
	"os/exec"
	"testing"
	"time"
)

// Only synthetic grants cross the pipe. No credentials in arguments or files.
func TestClients(t *testing.T) {
	if os.Getenv("CV_INTEROP") != "1" {
		t.Skip("requires Node and Flutter Dart SDK")
	}
	for _, client := range []string{"node", "dart"} {
		t.Run(client, func(t *testing.T) {
			l := newLab()
			h, _, _ := l.issue(t)
			ts := new(tickets)
			server := httptest.NewServer(exchange{engine: l.engine, redeem: ts.take, directory: verifiedTestDirectory(t, l), iosApproved: true})
			defer server.Close()
			c := command{At: l.now, Action: "visibility", Intent: nonce(), Public: true, Version: l.get(h).Version}
			c.Signature = enc.EncodeToString(ed25519.Sign(l.keys[h], payload(c, l.people[h])))
			var jobs []map[string]any
			for _, mode := range []string{"write", "read", "tamper", "expired", "wrong-key"} {
				var body any = map[string]string{"action": "me"}
				action := "me"
				if mode == "write" {
					body = c
					action = c.Action
				}
				id, g := ts.issue(l, h, action)
				if client == "node" {
					g.Platform = "web"
					ts.Store(id, g)
				}
				if mode == "wrong-key" {
					g.Response[0] ^= 1
				}
				jobs = append(jobs, map[string]any{"mode": mode, "command": body, "action": action, "expires": g.Expires, "ticket": enc.EncodeToString(id[:]), "request": enc.EncodeToString(g.Request[:]), "response": enc.EncodeToString(g.Response[:])})
			}
			input, _ := json.Marshal(map[string]any{"url": server.URL, "now": l.now, "jobs": jobs})
			ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
			defer cancel()
			cmd := exec.CommandContext(ctx, client, "tools/trusted_chain/interop.mjs")
			cmd.Dir = "../../../.."
			if client == "dart" {
				cmd.Dir += "/ansible_node/app"
				cmd.Args[1] = "tool/witness_interop.dart"
			}
			cmd.Stdin = bytes.NewReader(input)
			if err := cmd.Run(); err != nil {
				t.Fatalf("%s exchange failed: %v", client, err)
			}
			check(t, l.get(h).Public)
		})
	}
}
