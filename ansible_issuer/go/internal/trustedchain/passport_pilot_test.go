package trustedchain

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestPassportPilot(t *testing.T) {
	url := os.Getenv("CV_TEST_DB")
	if url == "" {
		t.Skip("disposable postgres required")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	check(t, err == nil && pool.Config().ConnConfig.Database == "cv_synthetic_test")
	defer pool.Close()
	sql := func(q string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, q, args...); err != nil {
			t.Fatal(err)
		}
	}
	sql(Schema)
	sql("INSERT INTO verified_nullifiers.cv_vault VALUES(true,0,'')")
	defer sql("DELETE FROM verified_nullifiers.cv_vault WHERE singleton")
	sql("CREATE TABLE public.verified_nullifiers(nullifier_hash text PRIMARY KEY,source text,tier integer,account_id text,bound_at timestamptz default now(), cooldown_until timestamptz default now(), status text default 'active',previous_account_id text,updated_at timestamptz default now())")
	defer sql("DROP TABLE public.verified_nullifiers")
	did := func(c string) string { return "did:elix:z" + strings.Repeat(c, 51) + "a" }
	c := Config{Pool: pool, Issuer: did("i"), IOSApproved: true, Hide: true}
	for _, key := range []*[32]byte{&c.IndexKey, &c.VaultKey, &c.SigningSeed, &c.TicketKey} {
		rand.Read(key[:])
	}
	a := NewPassportPilot(c, true).(*passportAuthority)
	c.Authority = a
	svc, err := NewService(c)
	check(t, err == nil)
	a.client.Transport = appleTransport(func(r *http.Request) (*http.Response, error) {
		check(t, r.URL.Host == "ansible-relay-prod-un73ay33jq-de.a.run.app")
		raw, _ := enc.DecodeString(strings.Split(strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer "), ".")[0])
		var f []any
		check(t, json.Unmarshal(raw, &f) == nil && f[0] == "elix:cv:account:v1")
		st := accountStatus{Hosted: true, Handle: "person", Nonce: f[3].(string)}
		if f[1] == did("a") || f[1] == did("b") {
			st.Tier = 2
			st.Passport = true
			st.Status = "active"
			st.Expires = time.Now().Add(time.Hour)
		}
		data, _ := json.Marshal(st)
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(data)))}, nil
	})
	l := newLab()
	l.now = time.Now().Unix()
	l.engine = svc.scoped(ctx).engine
	_, phoneA, _ := ed25519.GenerateKey(rand.Reader)
	_, phoneB, _ := ed25519.GenerateKey(rand.Reader)
	bind := func(name, action string, phone ed25519.PrivateKey) string {
		device := enc.EncodeToString(phone.Public().(ed25519.PublicKey))
		proof, _ := json.Marshal([]string{"elix:cv:binding:v1", did(name), "ios", device, action, nonce()})
		_, _, err := a.Authenticate(ctx, proof, action)
		check(t, err == nil)
		k := l.key("actor", did(name))
		l.keys[k] = phone
		l.people[k] = l.lookup(k)
		return k
	}
	sql("INSERT INTO public.verified_nullifiers(nullifier_hash,source,tier,account_id) VALUES ('one','passport_nfc',2,$1),('two','tw_fido',2,$2)", did("a"), did("b"))
	h := bind("h", "apply", phoneA)
	check(t, l.apply(h).Error == "device_unavailable")
	check(t, a.mark(ctx, l.key("device", l.people[h].Device)) == nil)
	check(t, l.apply(h).Phase == "pending")
	check(t, l.apply(bind("x", "apply", phoneA)).Error == "device_unavailable")
	first := bind("a", "scan", phoneB)
	second := bind("b", "scan", phoneB)
	check(t, !l.lookup(second).strong())
	r := l.attest(h, first)
	check(t, r.Used == 1 && l.get(h).VC == nil)
	sql("UPDATE public.verified_nullifiers SET source='passport_nfc' WHERE nullifier_hash='two'")
	sql("INSERT INTO public.verified_nullifiers(nullifier_hash,source,tier,account_id) VALUES('three','passport_nfc',2,$1)", did("b"))
	check(t, !l.lookup(second).strong())
	sql("DELETE FROM public.verified_nullifiers WHERE nullifier_hash='three'")
	check(t, l.call(second, command{Action: "scan", Target: l.qr(h).QR}).Error == "device_unavailable" && l.get(h).VC == nil && l.get(second).Used == 0)
	_, phoneC, _ := ed25519.GenerateKey(rand.Reader)
	second = bind("b", "scan", phoneC)
	check(t, l.attest(h, second).Used == 1 && l.get(h).VC != nil)
	check(t, l.call(first, command{Action: "withdraw", Target: l.get(first).Receipts[0]}).Error == "")
	check(t, l.get(h).Phase == "cooldown" && l.get(h).VC == nil)
	sql("UPDATE public.verified_nullifiers SET status='revoked' WHERE nullifier_hash='two'")
	check(t, !l.lookup(second).strong())
}
