package trustedchain

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

type localAuthority struct{ p Subject }

func (a *localAuthority) Authenticate(_ context.Context, proof []byte, _ string) (string, string, error) {
	if string(proof) != "fixture" {
		return "", "", unavailable
	}
	return a.p.DID, "ios", nil
}
func (a *localAuthority) Resolve(context.Context, string) (Subject, Evidence, error) {
	return a.p, Evidence{CrossSource: true, ValidUntil: time.Now().Add(time.Minute)}, nil
}

func TestClosedExchange(t *testing.T) {
	m := http.NewServeMux()
	Register(m, nil)
	w := httptest.NewRecorder()
	m.ServeHTTP(w, httptest.NewRequest("POST", exchangePath, nil))
	check(t, w.Code == 503 && w.Body.Len() == 0)
	_, err := NewService(Config{})
	check(t, err != nil)
}

func TestFormalExchange(t *testing.T) {
	url := os.Getenv("CV_TEST_DB")
	if url == "" {
		t.Skip("requires disposable Postgres")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	check(t, err == nil && pool.Config().ConnConfig.Database == "cv_synthetic_test")
	defer pool.Close()
	_, err = pool.Exec(ctx, Schema)
	check(t, err == nil)
	key, _, _ := ed25519.GenerateKey(rand.Reader)
	a := &localAuthority{Subject{DID: "did:example:test", Level: "lv0", Root: "opaque", Key: key, Device: "phone", Fresh: true, Possession: true, Integrity: true}}
	c := Config{Pool: pool, Authority: a, Issuer: "did:elix:z" + strings.Repeat("b", 51) + "q"}
	for _, k := range []*[32]byte{&c.VaultKey, &c.IndexKey, &c.TicketKey, &c.SigningSeed} {
		rand.Read(k[:])
	}
	s, err := NewService(c)
	check(t, err == nil)
	c.IndexKey = c.TicketKey
	_, err = NewService(c)
	check(t, err != nil)
	proof := []byte("fixture")
	_, _, err = s.Ticket(ctx, proof, "me")
	check(t, err != nil)
	a.p.DID = "did:elix:z" + strings.Repeat("a", 52)
	_, _, err = s.Ticket(ctx, proof, "apply")
	check(t, err != nil)
	id, g, err := s.Ticket(ctx, proof, "me")
	check(t, err == nil)
	_, err = pool.Exec(ctx, "INSERT INTO verified_nullifiers.cv_vault VALUES(true,0,'')")
	check(t, err == nil)
	defer pool.Exec(ctx, "DELETE FROM verified_nullifiers.cv_vault WHERE singleton")
	m := http.NewServeMux()
	Register(m, s)
	box, _ := aead(g.Request[:])
	body := append(id[:], box.Seal(nil, nil, []byte(`{"action":"me"}`), append([]byte(requestDomain), id[:]...))...)
	for _, code := range []int{200, 403} {
		r := httptest.NewRequest("POST", exchangePath, bytes.NewReader(body))
		r.Header.Set("Content-Type", "application/octet-stream")
		w := httptest.NewRecorder()
		m.ServeHTTP(w, r)
		check(t, w.Code == code)
	}
	did := a.p.DID
	_, _, err = s.Status(ctx, did, nonce())
	check(t, err == nil)
	generation := func() int64 {
		var gen int64
		err := pool.QueryRow(ctx, "SELECT generation FROM verified_nullifiers.cv_vault WHERE singleton").Scan(&gen)
		check(t, err == nil)
		return gen
	}
	gen := generation()
	a.p.Root = ""
	_, _, err = s.Status(ctx, did, nonce())
	check(t, err != nil && generation() == gen)
	a.p.Root = "opaque"
	a.p.DID = c.Issuer
	_, _, err = s.Status(ctx, did, nonce())
	check(t, err != nil && generation() == gen)
}
