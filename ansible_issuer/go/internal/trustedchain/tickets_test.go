package trustedchain

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"github.com/jackc/pgx/v5/pgxpool"
	"testing"
)

func testTickets(t *testing.T, l *lab, url string) {
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	check(t, err == nil)
	defer pool.Close()
	s := ticketStore{pool: l.db.pool, clock: l.clock}
	rand.Read(s.key[:])
	_, _, err = s.issue(ctx, "opaque", "device", "ios", "apply")
	check(t, err != nil)
	second := s
	second.pool = pool
	id, g, err := s.issue(ctx, "synthetic-account", "phone-secret", "ios", "me")
	check(t, err == nil)
	digest := sha256.Sum256(id[:])
	var raw []byte
	err = pool.QueryRow(ctx, "SELECT sealed FROM verified_nullifiers.cv_tickets WHERE digest=$1", digest[:]).Scan(&raw)
	check(t, err == nil && !bytes.Contains(raw, []byte(g.Device)) && !bytes.Contains(raw, g.Request[:]))
	results := make(chan bool, 2)
	for _, store := range []ticketStore{s, second} {
		go func() { got, err := store.take(ctx, id); results <- err == nil && got == g }()
	}
	check(t, (<-results) != (<-results))
	_, err = s.take(ctx, id)
	check(t, err != nil)
	id, _, err = s.issue(ctx, "actor", "device", "web", "me")
	check(t, err == nil)
	second.key[0] ^= 1
	_, err = second.take(ctx, id)
	check(t, err != nil)
	_, err = s.take(ctx, id)
	check(t, err != nil)
	id, _, err = s.issue(ctx, "actor", "device", "android", "withdraw")
	check(t, err == nil)
	expired, _, err := s.issue(ctx, "actor", "device", "web", "me")
	check(t, err == nil)
	l.now += 60
	_, err = s.take(ctx, id)
	check(t, err != nil)
	check(t, s.purge(ctx) == nil)
	digest = sha256.Sum256(expired[:])
	var exists bool
	err = pool.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM verified_nullifiers.cv_tickets WHERE digest=$1)", digest[:]).Scan(&exists)
	check(t, err == nil && !exists)
}
