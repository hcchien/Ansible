package trustedchain

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
)

// recoveryPoint is held outside the backup by the synthetic recovery operator.
// The complete latest authenticated image replays all deletions together.
// No fallback to the last readable (possibly revoked) snapshot.
type recoveryPoint struct {
	Generation int64
	Digest     [32]byte
}

func checkpoint(raw envelope) recoveryPoint {
	return recoveryPoint{raw.Generation, sha256.Sum256(raw.Payload)}
}
func restore(point recoveryPoint, images []envelope, key []byte) (*vault, error) {
	if point.Generation <= 0 {
		return nil, unavailable
	}
	for _, raw := range images {
		digest := sha256.Sum256(raw.Payload)
		if raw.Generation != point.Generation || subtle.ConstantTimeCompare(point.Digest[:], digest[:]) != 1 {
			continue
		}
		if _, err := decode(raw, key); err != nil {
			return nil, unavailable
		}
		return &vault{current: envelope{raw.Generation, append([]byte(nil), raw.Payload...)}, floor: point.Generation, key: append([]byte(nil), key...)}, nil
	}
	return nil, unavailable
}

// reconcile also runs when new issuance and public display are disabled.
func (e *engine) reconcile(ctx context.Context) error {
	if r := e.run(ctx, "", command{Action: "tick"}); r.Error != "" {
		return unavailable
	}
	return nil
}
