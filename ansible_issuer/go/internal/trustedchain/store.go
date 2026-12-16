// Package trustedchain is an isolated Issuer pilot. It has no production
// constructor or forum database dependency. Only synthetic subjects are enabled.
package trustedchain

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"sync"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var unavailable = errors.New("verification_pending")
var enc = base64.RawURLEncoding

func nonce() string { var b [32]byte; rand.Read(b[:]); return enc.EncodeToString(b[:]) }
func tag(secret []byte, domain string, parts ...string) string {
	h := hmac.New(sha256.New, secret)
	h.Write([]byte("elix:cv:v1:" + domain + ":"))
	for _, s := range parts {
		fmt.Fprintf(h, "%d:%s", len(s), s)
	}
	return enc.EncodeToString(h.Sum(nil))
}

// A single authenticated envelope serializes the small pilot across workers.
// No graph, device code or deduplication token is a SQL search key.
const Schema = `CREATE SCHEMA IF NOT EXISTS verified_nullifiers;
REVOKE ALL ON SCHEMA verified_nullifiers FROM PUBLIC;
CREATE TABLE IF NOT EXISTS verified_nullifiers.cv_vault (
 singleton boolean PRIMARY KEY CHECK(singleton), generation bigint NOT NULL, payload bytea NOT NULL);
REVOKE ALL ON verified_nullifiers.cv_vault FROM PUBLIC;
CREATE TABLE IF NOT EXISTS verified_nullifiers.cv_tickets (
 digest bytea PRIMARY KEY, expires bigint NOT NULL, sealed bytea NOT NULL);
CREATE INDEX IF NOT EXISTS cv_tickets_expiry ON verified_nullifiers.cv_tickets (expires);
REVOKE ALL ON verified_nullifiers.cv_tickets FROM PUBLIC;`

type envelope struct {
	Generation int64
	Payload    []byte
}
type vault struct {
	mu      sync.Mutex
	pool    *pgxpool.Pool
	current envelope
	key     []byte
	floor   int64
}

func aead(key []byte) (cipher.AEAD, error) {
	if len(key) != 32 {
		return nil, unavailable
	}
	c, e := aes.NewCipher(key)
	if e != nil {
		return nil, e
	}
	return cipher.NewGCMWithRandomNonce(c)
}
func aad(v int64) []byte { return []byte(fmt.Sprintf("verified_nullifiers/cv/v1/%d", v)) }
func decode(raw envelope, key []byte) (state, error) {
	s := state{Apps: map[string]*application{}, Devices: map[string]int64{}, Seen: map[string]memo{}, Revoked: map[string]int64{}, Rates: map[string][]int64{}}
	box, e := aead(key)
	if e != nil {
		return s, e
	}
	if raw.Generation == 0 && len(raw.Payload) == 0 {
		return s, nil
	}
	plain, e := box.Open(nil, nil, raw.Payload, aad(raw.Generation))
	if e != nil || json.Unmarshal(plain, &s) != nil {
		return state{}, unavailable
	}
	clear(plain)
	return s, nil
}
func (v *vault) update(ctx context.Context, newKey []byte, fn func(*state) error) error {
	v.mu.Lock()
	defer v.mu.Unlock()
	raw := v.current
	var tx pgx.Tx
	if v.pool != nil {
		var err error
		tx, err = v.pool.Begin(ctx)
		if err != nil {
			return unavailable
		}
		defer tx.Rollback(ctx)
		if err = tx.QueryRow(ctx, "SELECT generation,payload FROM verified_nullifiers.cv_vault WHERE singleton FOR UPDATE").Scan(&raw.Generation, &raw.Payload); err != nil {
			return unavailable
		}
	}
	if raw.Generation < v.floor {
		return unavailable
	}
	s, e := decode(raw, v.key)
	if e != nil {
		return e
	}
	if e = fn(&s); e != nil {
		return e
	}
	if newKey == nil {
		newKey = v.key
	}
	box, e := aead(newKey)
	if e != nil {
		return e
	}
	plain, e := json.Marshal(s)
	if e != nil {
		return unavailable
	}
	defer clear(plain)
	raw.Generation++
	raw.Payload = box.Seal(nil, nil, plain, aad(raw.Generation))
	if tx != nil {
		if _, e = tx.Exec(ctx, "UPDATE verified_nullifiers.cv_vault SET generation=$1,payload=$2 WHERE singleton", raw.Generation, raw.Payload); e != nil {
			return unavailable
		}
		if tx.Commit(ctx) != nil {
			return unavailable
		}
	} else {
		v.current = raw
	}
	v.floor = raw.Generation
	v.key = append([]byte(nil), newKey...)
	return nil
}
func (v *vault) rotate(ctx context.Context, key []byte) error {
	return v.update(ctx, key, func(*state) error { return nil })
}
