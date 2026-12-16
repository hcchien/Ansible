package trustedchain

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"github.com/trisaura/ansible_issuer/internal/nullifier"
	"net/http/httptest"
	"sync"
	"testing"
	"time"
)

type tickets struct{ sync.Map }

func (t *tickets) take(_ context.Context, id [32]byte) (grant, error) {
	v, ok := t.LoadAndDelete(id)
	if !ok {
		return grant{}, unavailable
	}
	return v.(grant), nil
}
func (t *tickets) issue(l *lab, h, action string) ([32]byte, grant) {
	var id [32]byte
	rand.Read(id[:])
	g := grant{Platform: "ios", Actor: h, Device: l.people[h].Device, Action: action, Issued: l.now, Expires: l.now + 60}
	rand.Read(g.Request[:])
	rand.Read(g.Response[:])
	t.Store(id, g)
	return id, g
}
func TestExchange(t *testing.T) {
	l := newLab()
	h := l.add("holder", "lv0")
	ts := new(tickets)
	x := exchange{engine: l.engine, redeem: ts.take, iosApproved: true}
	c := command{At: l.now, Action: "apply", Intent: nonce(), Accept: true}
	c.Signature = enc.EncodeToString(ed25519.Sign(l.keys[h], payload(c, l.people[h])))
	raw, _ := json.Marshal(c)
	request := func(change func(*grant)) ([]byte, grant) {
		id, g := ts.issue(l, h, c.Action)
		change(&g)
		ts.Store(id, g)
		box, _ := aead(g.Request[:])
		return append(id[:], box.Seal(nil, nil, raw, append([]byte(requestDomain), id[:]...))...), g
	}
	send := func(path string, b []byte, code int) []byte {
		r := httptest.NewRequest("POST", path, bytes.NewReader(b))
		r.Header.Set("Content-Type", "application/octet-stream")
		w := httptest.NewRecorder()
		x.ServeHTTP(w, r)
		check(t, w.Code == code && w.Header().Get("Cache-Control") == "private, no-store" && !bytes.Contains(w.Body.Bytes(), []byte("did:")))
		if code != 200 {
			check(t, w.Body.Len() == 0)
		}
		return w.Body.Bytes()
	}
	unchanged := func(*grant) {}
	for _, change := range []func(*grant){func(g *grant) { g.Expires = l.now }, func(g *grant) { g.Action = "me" }, func(g *grant) { g.Response = g.Request }} {
		b, _ := request(change)
		send(exchangePath, b, 403)
	}
	b, _ := request(unchanged)
	b[len(b)-1] ^= 1
	send(exchangePath, b, 403)
	b, _ = request(func(g *grant) { g.Device = "wrong" })
	send(exchangePath, b, 200)
	check(t, l.get(h).Phase == "none")
	var app string
	for i := 0; i < 2; i++ {
		b, g := request(unchanged)
		send(exchangePath+"?id=x", b, 403)
		sealed := send(exchangePath, b, 200)
		send(exchangePath, b, 403)
		box, _ := aead(g.Response[:])
		digest := sha256.Sum256(b)
		decoded, err := box.Open(nil, nil, sealed, append([]byte(responseDomain), digest[:]...))
		var r result
		check(t, err == nil && json.Unmarshal(decoded, &r) == nil && r.ID != "" && (app == "" || app == r.ID))
		app = r.ID
		digest[0] ^= 1
		_, err = box.Open(nil, nil, sealed, append([]byte(responseDomain), digest[:]...))
		check(t, err != nil)
	}
}

func TestLiveBinding(t *testing.T) {
	l := newLab()
	ctx := context.Background()
	now := l.clock()
	h, a, b := l.issue(t)
	store := nullifier.NewMemoryStore()
	proof := evidence{Account: "account-A", Hash: "opaque-source-binding", CrossSource: true, ValidUntil: now.Add(time.Hour)}
	row := nullifier.Binding{NullifierHash: proof.Hash, AccountID: proof.Account, Source: nullifier.SourcePassportNFC, Tier: 2, Status: nullifier.StatusActive, BoundAt: now}
	lookup := l.lookup
	l.lookup = func(k string) principal {
		p := lookup(k)
		if k != a {
			return p
		}
		return qualify(ctx, store, p, proof, l.clock())
	}
	check(t, !l.lookup(a).strong())
	put := func(r nullifier.Binding) { check(t, store.UpsertBinding(ctx, r) == nil) }
	for _, change := range []func(*nullifier.Binding){
		func(r *nullifier.Binding) { r.Source = nullifier.SourceTWFido },
		func(r *nullifier.Binding) { r.Tier = 1 },
		func(r *nullifier.Binding) { r.Status = nullifier.StatusRevoked },
		func(r *nullifier.Binding) { r.Status = nullifier.StatusSuspended },
		func(r *nullifier.Binding) { r.AccountID = "new-controller" },
	} {
		bad := row
		change(&bad)
		put(bad)
		check(t, !l.lookup(a).strong())
	}
	put(row)
	proof.CrossSource = false
	check(t, !l.lookup(a).strong())
	proof.CrossSource = true
	check(t, l.lookup(a).strong() && l.get(h).Phase == "active")
	l.now += 3600
	check(t, l.get(h).Phase == "review")
	proof.ValidUntil = now.Add(2 * time.Hour)
	check(t, l.get(h).Phase == "active")
	row.AccountID = "new-controller"
	put(row)
	check(t, l.get(h).Phase == "cooldown" && l.get(b).Used == 1)
}

func verifiedTestDirectory(t *testing.T, l *lab) directory {
	store := nullifier.NewMemoryStore()
	proofs := map[string]evidence{}
	for k, p := range l.people {
		if !p.strong() {
			continue
		}
		v := evidence{Account: nonce(), Hash: nonce(), CrossSource: true, ValidUntil: l.clock().Add(time.Hour)}
		proofs[k] = v
		check(t, store.UpsertBinding(context.Background(), nullifier.Binding{
			NullifierHash: v.Hash, AccountID: v.Account, Source: nullifier.Source(p.Source), Tier: 2, Status: nullifier.StatusActive, BoundAt: l.clock(),
		}) == nil)
	}
	return directory{store, func(_ context.Context, k string) evidence { return proofs[k] }}
}

func TestMissingDirectoryStopsIssue(t *testing.T) {
	l := newLab()
	h, a := l.add("h", "lv0"), l.add("a", "lv2")
	l.apply(h)
	c := l.prepare(h, a)
	scoped := *l
	scoped.engine = directory{}.scoped(context.Background(), l.engine)
	check(t, scoped.call(a, c).Error != "" && l.get(h).Progress == 0)
	scoped.engine = verifiedTestDirectory(t, l).scoped(context.Background(), l.engine)
	check(t, scoped.call(a, c).Used == 1)
}

func TestPlatformRollback(t *testing.T) {
	x := exchange{}
	for _, platform := range []string{"ios", "android", "web"} {
		for _, action := range []string{"apply", "challenge", "scan", "confirm", "transfer", "visibility"} {
			check(t, !x.permits(platform, command{Action: action, Public: true}))
		}
		for _, action := range []string{"me", "cancel", "withdraw", "revoke", "lost", "visibility"} {
			check(t, x.permits(platform, command{Action: action}))
		}
	}
	x.iosApproved = true
	for _, platform := range []string{"android", "web", "unknown", "ios"} {
		check(t, x.permits(platform, command{Action: "apply"}) == (platform == "ios"))
	}
}
