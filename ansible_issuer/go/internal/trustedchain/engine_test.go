package trustedchain

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"github.com/jackc/pgx/v5/pgxpool"
	"os"
	"strings"
	"testing"
	"time"
)

type lab struct {
	*engine
	people map[string]principal
	keys   map[string]ed25519.PrivateKey
	now    int64
}

func newLab() *lab {
	_, key, _ := ed25519.GenerateKey(rand.Reader)
	l := &lab{engine: &engine{db: &vault{key: []byte(nonce()[:32])}, index: []byte(nonce()[:32]), signer: key}, people: map[string]principal{}, keys: map[string]ed25519.PrivateKey{}, now: 1800000000}
	l.clock = func() time.Time { return time.Unix(l.now, 0) }
	l.lookup = func(k string) principal { return l.people[k] }
	return l
}
func (l *lab) add(name, level string) string {
	did := "did:example:" + name
	k := l.key("actor", did)
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	l.people[k] = principal{DID: did, Handle: name, Root: "root-" + name, Device: "phone-" + name, Level: level, Source: "passport_nfc", Key: pub, Integrity: true, Recall: true, Possession: true, Fresh: true}
	l.keys[k] = priv
	return k
}
func (l *lab) call(k string, c command) result {
	if c.Intent == "" {
		c.Intent = nonce()
	}
	if c.At == 0 {
		c.At = l.now
	}
	c.Signature = enc.EncodeToString(ed25519.Sign(l.keys[k], payload(c, l.people[k])))
	return l.run(context.Background(), k, c)
}
func (l *lab) get(k string) result   { return l.call(k, command{Action: "me"}) }
func (l *lab) apply(k string) result { return l.call(k, command{Action: "apply", Accept: true}) }
func (l *lab) qr(k string) result {
	r := l.get(k)
	return l.call(k, command{Action: "challenge", Target: r.ID, Version: r.Version})
}
func (l *lab) prepare(h, w string) command {
	qr := l.qr(h)
	scan := l.call(w, command{Action: "scan", Target: qr.QR})
	if scan.Code == "" || scan.Code != qr.Code {
		return command{Action: "confirm", Target: qr.QR}
	}
	c := command{Action: "confirm", Target: qr.QR, Version: scan.Version, Code: scan.Code, Accept: true, Intent: nonce()}
	if l.call(h, c).Error != "" {
		panic("holder confirmation failed")
	}
	return c
}
func (l *lab) attest(h, w string) result { return l.call(w, l.prepare(h, w)) }
func check(t *testing.T, ok bool) {
	t.Helper()
	if !ok {
		t.Fatal("invariant failed")
	}
}
func (l *lab) issue(t *testing.T) (string, string, string) {
	h, a, b := l.add("holder", "lv0"), l.add("A", "lv2"), l.add("B", "lv2")
	check(t, l.apply(h).Phase == "pending")
	check(t, l.attest(h, a).Used == 1)
	c := l.prepare(h, b)
	r := l.call(b, c)
	check(t, r.Error == "" && r.Used == 1 && l.call(b, c).Used == 1)
	check(t, l.get(h).Phase == "active")
	return h, a, b
}
func TestSubjectAndChallenge(t *testing.T) {
	l := newLab()
	h, a, b := l.add("h", "lv1"), l.add("A", "lv2"), l.add("B", "lv2")
	l.apply(h)
	q := l.qr(h)
	q2 := l.qr(h)
	check(t, len(q.QR) == 43 && q.QR != q2.QR)
	check(t, l.call(a, command{Action: "scan", Target: q.QR}).Error == "challenge_expired")
	l.now += 120
	check(t, l.call(a, command{Action: "scan", Target: q2.QR}).Error == "challenge_expired")
	for _, root := range []string{"", l.people[h].Root} {
		p := l.people[b]
		p.Root = root
		l.people[b] = p
		check(t, l.attest(h, b).Error != "")
	}
	c := l.prepare(h, a)
	c.Accept = false
	check(t, l.call(a, c).Used == 0 && l.get(h).Progress == 0)
	c = l.prepare(h, a)
	p := l.people[a]
	p.Level = "revoked"
	l.people[a] = p
	check(t, l.call(a, c).Error != "" && l.get(h).Progress == 0)
	p.Level = "lv2"
	l.people[a] = p
	check(t, l.attest(h, a).Used == 1)
	p = l.people[b]
	p.Source = "tw_fido"
	p.Root = l.people[a].Root
	l.people[b] = p
	check(t, l.attest(h, b).Error != "" && l.get(b).Used == 1)
	p.Root = "other"
	l.people[b] = p
	check(t, l.attest(h, b).Used == 1)
	x := l.add("x", "lv0")
	l.apply(x)
	l.attest(x, b)
	check(t, l.attest(x, a).Error != "" && l.get(x).Progress == 1)
	l.now += day
	check(t, l.get(b).Used == 1 && l.get(x).Phase == "none")
}
func TestPrivacyAndRevocation(t *testing.T) {
	l := newLab()
	h, a, b := l.issue(t)
	r := l.get(h)
	check(t, !r.Public && r.VC.Until-l.now == 180*day)
	proof, _ := enc.DecodeString(r.VC.Proof)
	doc := *r.VC
	doc.Proof = ""
	raw, _ := json.Marshal(doc)
	check(t, ed25519.Verify(l.signer.Public().(ed25519.PublicKey), raw, proof))
	for _, k := range []string{h, a, b} {
		raw, _ := json.Marshal(l.get(k))
		for _, value := range []string{"did:example:A", "did:example:B", "phone-", "root-", l.key("seat", l.people[a].Root)} {
			check(t, !strings.Contains(string(raw), value))
		}
	}
	r = l.call(h, command{Action: "visibility", Version: r.Version, Public: true})
	check(t, r.Public)
	l.stopApply = true
	l.stopIssue = true
	l.hide = true
	check(t, !l.get(h).Public)
	receipt := l.get(a).Receipts[0]
	check(t, l.call(b, command{Action: "withdraw", Target: receipt}).Error != "")
	check(t, l.call(a, command{Action: "withdraw", Target: receipt}).Error == "")
	check(t, l.get(h).Phase == "cooldown" && l.get(h).VC == nil && l.get(b).Used == 1)
	l.now += 30 * day
	check(t, l.get(a).Used == 0 && l.get(h).Phase == "none")
	s, _ := decode(l.db.current, l.db.key)
	check(t, len(s.Revoked) == 1 && len(s.Apps) == 0 && len(s.Seen) == 0)
	l.now += 150 * day
	l.get(h)
	s, _ = decode(l.db.current, l.db.key)
	check(t, len(s.Revoked) == 0)
}
func TestRecovery(t *testing.T) {
	for _, action := range []string{"renew", "transferred", "revoked", "upgrade", "deadline", "late-check", "natural", "suspension", "lost", "transfer"} {
		t.Run(action, func(t *testing.T) {
			l := newLab()
			h, a, _ := l.issue(t)
			p := l.people[a]
			owner := l.people[h]
			r := l.get(h)
			switch action {
			case "natural":
				l.now += 180 * day
			case "upgrade":
				owner.Level = "lv2"
				l.people[h] = owner
			case "lost":
				l.call(h, command{Action: "lost", Version: r.Version})
				check(t, l.get(h).Phase == "cooldown")
				return
			case "transfer":
				n := owner
				n.Device = "replacement"
				l.people[l.key("transfer", "test")] = n
				x := l.call(h, command{Action: "transfer", Version: r.Version, Target: "test", Accept: true})
				check(t, x.Phase == "active" && x.Until == r.Until && l.get(a).Used == 1)
				y := l.add("other", "lv0")
				n = l.people[y]
				n.Device = owner.Device
				l.people[y] = n
				check(t, l.apply(y).Error == "device_unavailable")
				l.now += 30 * day
				check(t, l.apply(y).Phase == "pending")
				return
			case "late-check":
				p.Level = "expired"
				p.expiredAt = l.now
				l.people[a] = p
				l.now += 8 * day
				check(t, l.get(h).Phase == "cooldown")
				return
			case "suspension":
				owner.Level = "suspended"
				l.people[h] = owner
				check(t, l.get(h).Phase == "review")
				owner.Level = "lv0"
				l.people[h] = owner
				check(t, l.get(h).Phase == "active")
				return
			default:
				p.Level = "expired"
				l.people[a] = p
				check(t, l.get(h).Phase == "review" && l.get(a).Used == 1)
				l.now += day
				if action == "renew" {
					p.Level = "lv2"
					l.people[a] = p
					check(t, l.get(h).Phase == "active" && l.get(h).Until == r.Until)
					return
				}
				if action == "deadline" {
					l.now += 6 * day
				} else {
					p.Level = action
					l.people[a] = p
				}
				check(t, l.get(h).Phase == "cooldown")
				return
			}
			check(t, l.get(a).Used == 0 && l.get(h).Phase == "none")
		})
	}
}
func TestRotationAndStaleBackup(t *testing.T) {
	l := newLab()
	h, a, _ := l.issue(t)
	old := l.db.current
	key := l.db.key
	check(t, !strings.Contains(string(old.Payload), "holder"))
	check(t, l.db.rotate(context.Background(), []byte(nonce()[:32])) == nil)
	_, err := decode(l.db.current, key)
	check(t, err != nil && l.get(a).Used == 1)
	l.call(h, command{Action: "revoke", Version: l.get(h).Version})
	current := l.db.current
	l.db.current = old
	l.db.key = key
	check(t, l.get(h).Error == "verification_pending")
	l.db.current = current
	current.Payload[0] ^= 1
	check(t, l.get(h).Error == "verification_pending")
}
func race(t *testing.T, l, l2 *lab) {
	a := l.add("w", "lv2")
	for i := 0; i < 9; i++ {
		h := l.add(fmt.Sprint(i), "lv0")
		l.apply(h)
		check(t, l.attest(h, a).Used == i+1)
	}
	h, j := l.add("x", "lv1"), l.add("y", "lv0")
	l.apply(h)
	l.apply(j)
	x, y := l.prepare(h, a), l.prepare(j, a)
	done := make(chan result, 2)
	go func() { done <- l.call(a, x) }()
	go func() { done <- l2.call(a, y) }()
	r, q := <-done, <-done
	check(t, (r.Error == "") != (q.Error == "") && l.get(a).Used == 10)
	alias := l.add("alias", "lv2")
	p := l.people[alias]
	p.Root = l.people[a].Root
	p.Source = "tw_fido"
	l.people[alias] = p
	check(t, l.get(alias).Used == 10 && len(l.get(alias).Receipts) == 0)
}
func TestLastSeat(t *testing.T) { l := newLab(); race(t, l, l) }
func TestDevices(t *testing.T) {
	l := newLab()
	x, y := l.add("x", "lv0"), l.add("y", "lv1")
	p := l.people[y]
	p.Device = l.people[x].Device
	l.people[y] = p
	ch := make(chan result, 2)
	go func() { ch <- l.apply(x) }()
	go func() { ch <- l.apply(y) }()
	r, q := <-ch, <-ch
	check(t, (r.Error == "") != (q.Error == ""))
	z := l.add("z", "lv1")
	p = l.people[z]
	p.Recall = false
	l.people[z] = p
	check(t, l.apply(z).Error == "device_unavailable")
}
func TestPostgres(t *testing.T) {
	url := os.Getenv("CV_TEST_DB")
	if url == "" {
		t.Skip("dedicated synthetic database required")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal("connection")
	}
	defer pool.Close()
	if pool.Config().ConnConfig.Database != "cv_synthetic_test" {
		t.Fatal("wrong test database")
	}
	if _, err = pool.Exec(ctx, Schema); err != nil {
		t.Fatal(err)
	}
	l := newLab()
	l.db.pool = pool
	if _, err = pool.Exec(ctx, "INSERT INTO verified_nullifiers.cv_vault VALUES(true,0,'')"); err != nil {
		t.Fatal(err)
	}
	defer pool.Exec(ctx, "DELETE FROM verified_nullifiers.cv_vault WHERE singleton")
	copyEngine := *l.engine
	copyEngine.db = &vault{pool: pool, key: l.db.key}
	peer := *l
	peer.engine = &copyEngine
	race(t, l, &peer)
	t.Run("atomic tickets", func(t *testing.T) { testTickets(t, l, url) })
	// The session role is created in a rolled back transaction in the test DB.
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	if _, err = tx.Exec(ctx, "CREATE ROLE cv_unprivileged_reader NOLOGIN; SET LOCAL ROLE cv_unprivileged_reader"); err != nil {
		t.Fatal(err)
	}
	if _, err = tx.Exec(ctx, "SELECT payload FROM verified_nullifiers.cv_vault"); err == nil || !strings.Contains(err.Error(), "42501") {
		t.Fatal("unexpected ordinary role access")
	}
}
func TestRestoreAndPurge(t *testing.T) {
	l := newLab()
	h, a, _ := l.issue(t)
	before := l.db.current
	l.call(h, command{Action: "revoke", Version: l.get(h).Version})
	l.now += 31 * day
	l.stopIssue = true
	l.hide = true
	check(t, l.reconcile(context.Background()) == nil)
	clean := l.db.current
	cp := checkpoint(clean)
	_, err := restore(cp, []envelope{before}, l.db.key)
	check(t, err != nil)
	db, err := restore(cp, []envelope{before, clean}, l.db.key)
	check(t, err == nil)
	l.db = db
	check(t, l.get(h).VC == nil && l.get(a).Used == 0)
}
func TestIntentAndPurpose(t *testing.T) {
	l := newLab()
	h := l.add("h", "lv0")
	for _, domain := range []string{"actor", "device", "pair", "intent"} {
		check(t, l.key(domain, "root") != l.key("seat", "root"))
	}
	c := command{Action: "apply", Intent: nonce(), Accept: true, At: l.now}
	r := l.call(h, c)
	check(t, r.ID != "" && r.ID == l.call(h, c).ID)
	fresh := l.qr(h)
	replay := l.call(h, c)
	check(t, replay.Version == fresh.Version && replay.QR == fresh.QR)
	c.Action = "cancel"
	check(t, l.call(h, c).Error != "")
	l.now += day + 1
	c.Action = "apply"
	check(t, l.call(h, c).Error != "" && l.get(h).Phase == "none")
}

func TestIssuanceRequiresFirstDeviceAndBoundCredential(t *testing.T) {
	for _, change := range []string{"recall", "device", "success"} {
		l := newLab()
		h, a, b := l.add("owner", "lv1"), l.add("one", "lv2"), l.add("two", "lv2")
		check(t, l.apply(h).Phase == "pending" && l.attest(h, a).Used == 1 && l.get(h).VC == nil)
		c := l.prepare(h, b)
		p := l.people[a]
		switch change {
		case "recall":
			p.Recall = false
		case "device":
			p.Device = "new"
		}
		l.people[a] = p
		r := l.call(b, c)
		if change != "success" {
			check(t, r.Error != "" && l.get(h).VC == nil)
			continue
		}
		vc := l.get(h).VC
		check(t, r.VC == nil && vc != nil && l.call(b, c).Error == "" && l.get(h).VC.Ref == vc.Ref)
		check(t, l.db.update(context.Background(), nil, func(s *state) error {
			s.Apps[h].VC.Subject = l.people[a].DID
			return nil
		}) == nil)
		check(t, l.get(h).VC == nil && l.get(h).Error == "verification_pending")
	}
}

func TestReservationReconciliation(t *testing.T) {
	l := newLab()
	h, a, b := l.add("holder", "lv0"), l.add("one", "lv2"), l.add("two", "lv2")
	service := Service{policy: exchange{engine: l.engine}}
	var held reservation
	allow := false
	l.reserve = func(device, lease string, until int64) bool {
		held = reservation{device, lease, until}
		return allow
	}
	check(t, l.apply(h).Error == "device_unavailable")
	slot, _, err := service.reconcile(context.Background(), held.Device)
	check(t, err == nil && slot.Until == 0)
	allow = true
	check(t, l.apply(h).Phase == "pending")
	first := held
	check(t, l.attest(h, a).Used == 1)
	c := l.prepare(h, b)
	allow = false
	check(t, l.call(b, c).Error == "device_unavailable" && l.get(h).VC == nil)
	slot, v, err := service.reconcile(context.Background(), held.Device)
	check(t, err == nil && slot.Lease == first.Lease && slot.Until == first.Until)
	allow = true
	check(t, l.attest(h, b).Used == 1)
	r := l.get(h)
	slot, next, err := service.reconcile(context.Background(), held.Device)
	check(t, err == nil && next > v && slot.Until == r.VC.Until && slot.Lease == held.Lease)
	check(t, l.call(h, command{Action: "revoke", Version: r.Version}).Phase == "cooldown")
	slot, _, err = service.reconcile(context.Background(), held.Device)
	check(t, err == nil && slot.Until == l.now+30*day)
	l.now += 31 * day
	slot, _, err = service.reconcile(context.Background(), held.Device)
	check(t, err == nil && slot.Until == 0)
}
