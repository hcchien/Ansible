package api

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

var ErrInvalidDerivedChallenge = errors.New("invalid_derived_challenge")

const derivedChallengeTTL = 5 * time.Minute

// DerivedChallenge stores only hashes of the nonce and complete request
// binding. In particular, the source-document fingerprint is not retained as
// a queryable server-side column.
type DerivedChallenge struct {
	ID, DID, NonceHash, BindingHash, Issuer string
	ExpiresAt                               time.Time
	ConsumedAt                              *time.Time
}

type DerivedChallengeStore interface {
	PutDerivedChallenge(DerivedChallenge) error
	GetDerivedChallenge(id string, now time.Time) (DerivedChallenge, error)
	ConsumeDerivedChallenge(id, did, nonceHash, bindingHash string, now time.Time) error
}

type MemoryDerivedChallengeStore struct {
	mu         sync.Mutex
	challenges map[string]DerivedChallenge
}

func NewMemoryDerivedChallengeStore() *MemoryDerivedChallengeStore {
	return &MemoryDerivedChallengeStore{challenges: make(map[string]DerivedChallenge)}
}

func (s *MemoryDerivedChallengeStore) PutDerivedChallenge(challenge DerivedChallenge) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, exists := s.challenges[challenge.ID]; exists {
		return ErrInvalidDerivedChallenge
	}
	s.challenges[challenge.ID] = challenge
	return nil
}

func (s *MemoryDerivedChallengeStore) GetDerivedChallenge(id string, now time.Time) (DerivedChallenge, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	challenge, exists := s.challenges[id]
	if !exists || challenge.ConsumedAt != nil || !now.Before(challenge.ExpiresAt) {
		return DerivedChallenge{}, ErrInvalidDerivedChallenge
	}
	return challenge, nil
}

func (s *MemoryDerivedChallengeStore) ConsumeDerivedChallenge(id, did, nonceHash, bindingHash string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	challenge, exists := s.challenges[id]
	if !exists || challenge.ConsumedAt != nil || challenge.DID != did || challenge.NonceHash != nonceHash || challenge.BindingHash != bindingHash || !now.Before(challenge.ExpiresAt) {
		return ErrInvalidDerivedChallenge
	}
	challenge.ConsumedAt = &now
	s.challenges[id] = challenge
	return nil
}

type PostgresDerivedChallengeStore struct{ pool *pgxpool.Pool }

func NewPostgresDerivedChallengeStore(pool *pgxpool.Pool) *PostgresDerivedChallengeStore {
	return &PostgresDerivedChallengeStore{pool: pool}
}

func (s *PostgresDerivedChallengeStore) PutDerivedChallenge(challenge DerivedChallenge) error {
	_, err := s.pool.Exec(context.Background(), `INSERT INTO derived_credential_challenges
		(id,did,nonce_hash,binding_hash,issuer,expires_at) VALUES ($1,$2,$3,$4,$5,$6)`,
		challenge.ID, challenge.DID, challenge.NonceHash, challenge.BindingHash, challenge.Issuer, challenge.ExpiresAt)
	return err
}

func (s *PostgresDerivedChallengeStore) GetDerivedChallenge(id string, now time.Time) (DerivedChallenge, error) {
	var challenge DerivedChallenge
	err := s.pool.QueryRow(context.Background(), `SELECT id,did,nonce_hash,binding_hash,issuer,expires_at,consumed_at
		FROM derived_credential_challenges WHERE id=$1 AND consumed_at IS NULL AND expires_at>$2`, id, now).Scan(
		&challenge.ID, &challenge.DID, &challenge.NonceHash, &challenge.BindingHash, &challenge.Issuer, &challenge.ExpiresAt, &challenge.ConsumedAt)
	if err != nil {
		return DerivedChallenge{}, ErrInvalidDerivedChallenge
	}
	return challenge, nil
}

func (s *PostgresDerivedChallengeStore) ConsumeDerivedChallenge(id, did, nonceHash, bindingHash string, now time.Time) error {
	tag, err := s.pool.Exec(context.Background(), `UPDATE derived_credential_challenges SET consumed_at=$5
		WHERE id=$1 AND did=$2 AND nonce_hash=$3 AND binding_hash=$4 AND consumed_at IS NULL AND expires_at>$5`, id, did, nonceHash, bindingHash, now)
	if err != nil || tag.RowsAffected() != 1 {
		return ErrInvalidDerivedChallenge
	}
	return nil
}

func newDerivedChallenge(did, issuer, bindingHash string, now time.Time) (DerivedChallenge, string, error) {
	idRaw, nonceRaw := make([]byte, 16), make([]byte, 32)
	if _, err := rand.Read(idRaw); err != nil {
		return DerivedChallenge{}, "", err
	}
	if _, err := rand.Read(nonceRaw); err != nil {
		return DerivedChallenge{}, "", err
	}
	id := base64.RawURLEncoding.EncodeToString(idRaw)
	nonce := base64.RawURLEncoding.EncodeToString(nonceRaw)
	return DerivedChallenge{
		ID: id, DID: did, NonceHash: hashDerivedNonce(nonce),
		BindingHash: bindingHash, Issuer: issuer, ExpiresAt: now.Add(derivedChallengeTTL),
	}, nonce, nil
}

func derivedChallengeBindingHash(holderDID, sourceKind, sourceDigest, requestedClaim, purpose, consentVersion string) (string, error) {
	payload, err := json.Marshal(struct {
		Protocol       string `json:"protocol"`
		HolderDID      string `json:"holder_did"`
		SourceKind     string `json:"source_kind"`
		SourceDigest   string `json:"source_digest"`
		RequestedClaim string `json:"requested_claim"`
		Purpose        string `json:"purpose"`
		ConsentVersion string `json:"consent_version"`
	}{
		Protocol: "elix-derived-credential-request-v1", HolderDID: holderDID,
		SourceKind: sourceKind, SourceDigest: sourceDigest,
		RequestedClaim: requestedClaim, Purpose: purpose, ConsentVersion: consentVersion,
	})
	if err != nil {
		return "", err
	}
	digest := sha256.Sum256(payload)
	return hex.EncodeToString(digest[:]), nil
}

func hashDerivedNonce(nonce string) string {
	digest := sha256.Sum256([]byte(nonce))
	return hex.EncodeToString(digest[:])
}

var _ DerivedChallengeStore = (*MemoryDerivedChallengeStore)(nil)
var _ DerivedChallengeStore = (*PostgresDerivedChallengeStore)(nil)
