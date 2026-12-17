package trustedchain

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"net/http/httptest"
	"os"
	"os/exec"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestThreeClients(t *testing.T) {
	if os.Getenv("CV_INTEROP") != "1" || os.Getenv("CV_TEST_DB") == "" {
		t.Skip("requires Dart and isolated test database")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	pool, err := pgxpool.New(ctx, os.Getenv("CV_TEST_DB"))
	check(t, err == nil)
	defer pool.Close()
	check(t, pool.Config().ConnConfig.Database == "cv_synthetic_test")
	_, err = pool.Exec(ctx, Schema)
	check(t, err == nil)
	l := newLab()
	actors := []string{l.add("holder", "lv0"), l.add("first", "lv2"), l.add("second", "lv2")}
	cmd := exec.CommandContext(ctx, "dart", "tool/witness_flow.dart")
	cmd.Dir = "../../../../ansible_node/app"
	stdin, err := cmd.StdinPipe()
	check(t, err == nil)
	stdout, err := cmd.StdoutPipe()
	check(t, err == nil)
	check(t, cmd.Start() == nil)
	defer stdin.Close()
	var keys [][]byte
	check(t, json.NewDecoder(bufio.NewReader(stdout)).Decode(&keys) == nil && len(keys) == 3)
	for i, k := range actors {
		p := l.people[k]
		check(t, len(keys[i]) == ed25519.PublicKeySize)
		p.Key = keys[i]
		l.people[k] = p
	}
	x := exchange{engine: l.engine, directory: verifiedTestDirectory(t, l), iosApproved: true, androidApproved: true}
	store := ticketStore{pool: pool, clock: l.clock, policy: x}
	rand.Read(store.key[:])
	x.redeem = store.take
	server := httptest.NewServer(x)
	defer server.Close()
	var users []map[string]any
	for i, k := range actors {
		platform := "ios"
		actions := []string{"apply", "challenge", "me", "confirm", "me", "challenge", "me", "confirm", "me", "visibility", "visibility", "me"}
		if i != 0 {
			platform = "android"
			actions = []string{"scan", "confirm"}
			if i == 1 {
				actions = append(actions, "withdraw")
			}
		}
		grants := map[string][]map[string]any{}
		for _, action := range actions {
			id, g, err := store.issue(ctx, k, l.people[k].Device, platform, action)
			check(t, err == nil)
			grants[action] = append(grants[action], map[string]any{"id": id[:], "request": g.Request[:], "response": g.Response[:], "expires": g.Expires})
		}
		users = append(users, map[string]any{"did": l.people[k].DID, "device": l.people[k].Device, "tickets": grants})
	}
	check(t, json.NewEncoder(stdin).Encode(map[string]any{"actors": users, "now": l.now, "issuer": l.issuerID(), "verifyKey": []byte(l.signer.Public().(ed25519.PublicKey)), "url": server.URL}) == nil)
	stdin.Close()
	if err := cmd.Wait(); err != nil {
		t.Fatalf("three-party exchange: %v", err)
	}
	check(t, l.get(actors[0]).Phase == "cooldown")
}

func TestBrowserAccount(t *testing.T) {
	if os.Getenv("CV_BROWSER") != "1" {
		t.Skip("requires Chrome and playwright-core")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	l := newLab()
	h, _, _ := l.issue(t)
	ts := new(tickets)
	x := exchange{engine: l.engine, directory: verifiedTestDirectory(t, l), iosApproved: true, redeem: ts.take}
	grants := map[string][]map[string]any{}
	for _, action := range []string{"me", "visibility", "me", "visibility", "me", "revoke", "me"} {
		id, g := ts.issue(l, h, action)
		g.Platform = "web"
		ts.Store(id, g)
		grants[action] = append(grants[action], map[string]any{"id": id[:], "request": g.Request[:], "response": g.Response[:], "expires": g.Expires})
	}
	server := httptest.NewServer(x)
	defer server.Close()
	cmd := exec.CommandContext(ctx, "node", "tools/trusted_chain/browser_flow.mjs")
	cmd.Dir = "../../../.."
	in, err := cmd.StdinPipe()
	check(t, err == nil)
	defer in.Close()
	out, err := cmd.StdoutPipe()
	check(t, err == nil)
	check(t, cmd.Start() == nil)
	p := l.people[h]
	check(t, json.NewEncoder(in).Encode(map[string]any{"url": server.URL, "did": p.DID, "device": p.Device, "now": l.now, "issuer": l.issuerID(), "verifyKey": []byte(l.signer.Public().(ed25519.PublicKey)), "tickets": grants}) == nil)
	var pub []byte
	check(t, json.NewDecoder(out).Decode(&pub) == nil && len(pub) == ed25519.PublicKeySize)
	// Publish the newly registered synthetic key before allowing the browser's
	// first exchange. Synchronize with the server through the vault lock.
	l.db.mu.Lock()
	p.Key = pub
	l.people[h] = p
	l.db.mu.Unlock()
	_, err = in.Write([]byte("ok\n"))
	check(t, err == nil)
	in.Close()
	if err := cmd.Wait(); err != nil {
		t.Fatalf("browser exchange: %v", err)
	}
	check(t, l.get(h).Phase == "cooldown")
}
