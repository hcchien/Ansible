package trustedchain

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Only the isolated session authority may issue after authenticating the
// session. The dedicated envelope key must be shared by all redeeming workers.
type ticketStore struct {
	pool   *pgxpool.Pool
	key    [32]byte
	clock  func() time.Time
	policy exchange
}

func ticketAAD(digest [32]byte) []byte {
	return append([]byte("elix:cv:ticket:v1:"), digest[:]...)
}

func (s ticketStore) issue(ctx context.Context, actor, device, platform, action string) ([32]byte, grant, error) {
	var id [32]byte
	if s.pool == nil || s.key == [32]byte{} || s.clock == nil || actor == "" || device == "" ||
		!s.policy.permits(platform, command{Action: action}) {
		return id, grant{}, unavailable
	}
	now := s.clock().Unix()
	g := grant{Actor: actor, Device: device, Platform: platform, Action: action, Issued: now, Expires: now + 60}
	rand.Read(id[:])
	rand.Read(g.Request[:])
	rand.Read(g.Response[:])
	digest := sha256.Sum256(id[:])
	box, err := aead(s.key[:])
	if err != nil {
		return [32]byte{}, grant{}, unavailable
	}
	raw, err := json.Marshal(g)
	if err != nil {
		return [32]byte{}, grant{}, unavailable
	}
	defer clear(raw)
	sealed := box.Seal(nil, nil, raw, ticketAAD(digest))
	_, err = s.pool.Exec(ctx, "INSERT INTO verified_nullifiers.cv_tickets (digest,expires,sealed) VALUES ($1,$2,$3)", digest[:], g.Expires, sealed)
	if err != nil {
		return [32]byte{}, grant{}, unavailable
	}
	return id, g, nil
}

// A single DELETE claims the ticket, even across processes. Never put a
// consumed ticket back on a failed request or an uncertain network response.
func (s ticketStore) take(ctx context.Context, id [32]byte) (grant, error) {
	if s.pool == nil || s.clock == nil || s.key == [32]byte{} {
		return grant{}, unavailable
	}
	digest := sha256.Sum256(id[:])
	var sealed []byte
	err := s.pool.QueryRow(ctx, "DELETE FROM verified_nullifiers.cv_tickets WHERE digest=$1 RETURNING sealed", digest[:]).Scan(&sealed)
	if err != nil {
		return grant{}, unavailable
	}
	box, err := aead(s.key[:])
	if err != nil {
		return grant{}, unavailable
	}
	raw, err := box.Open(nil, nil, sealed, ticketAAD(digest))
	if err != nil {
		return grant{}, unavailable
	}
	defer clear(raw)
	var g grant
	now := s.clock().Unix()
	if json.Unmarshal(raw, &g) != nil || now < g.Issued || now >= g.Expires {
		return grant{}, unavailable
	}
	return g, nil
}

func (s ticketStore) purge(ctx context.Context) error {
	if s.pool == nil || s.clock == nil {
		return unavailable
	}
	_, err := s.pool.Exec(ctx, "DELETE FROM verified_nullifiers.cv_tickets WHERE expires <= $1", s.clock().Unix())
	if err != nil {
		return unavailable
	}
	return nil
}
