package api

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"regexp"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	ErrInvalidNaturalPersonCardChallenge = errors.New("invalid_natural_person_card_challenge")
	ErrInvalidNaturalPersonCardProof     = errors.New("invalid_natural_person_card_proof")
	errNaturalPersonCardDIDControl       = errors.New("natural_person_card_did_control_failed")
	reSHA256Identifier                   = regexp.MustCompile(`^sha256:[0-9a-f]{64}$`)
)

const (
	naturalPersonCardChallengeTTL = 10 * time.Minute
	naturalPersonCardScope        = "elix-tw-natural-person-card-personhood-v1"
)

// NaturalPersonCardProof is the privacy-preserving envelope accepted from a
// Wallet. Certificate bytes, subject DNs, national IDs, card signatures and
// APDU transcripts are deliberately absent: they are private witness material
// for the device-local prover and must never cross this API boundary.
type NaturalPersonCardProof struct {
	DID, ChallengeID, ChallengeNonce, ChallengeIssuer, ChallengeScope string
	ZKPProof, ZKPCircuitVersion, VerificationKeyHash, RevocationRoot  string
}

type NaturalPersonCardProofResult struct {
	// VerifierScopedNullifier must be an approved keyed OPRF or government ICS
	// pseudonym output. A plain national-ID hash is forbidden because Taiwan ID
	// values are enumerable. It is HMAC-committed again before persistence.
	VerifierScopedNullifier string
	ChallengeBinding        string
	RevocationRoot          string
	RevocationCheckedAt     time.Time
}

type NaturalPersonCardProofVerifier interface {
	VerifyNaturalPersonCardProof(NaturalPersonCardProof) (NaturalPersonCardProofResult, error)
}

type NaturalPersonCardDIDControlVerifier interface {
	VerifyNaturalPersonCardIssue(NaturalPersonCardIssueAuthorization) error
}

type NaturalPersonCardIssueAuthorization struct {
	DID, ChallengeID, ChallengeNonce, ChallengeIssuer, ChallengeScope string
	ZKPProof, ZKPCircuitVersion, VerificationKeyHash, RevocationRoot  string
	SignatureHex                                                      string
}

func (a NaturalPersonCardIssueAuthorization) canonicalPayload() ([]byte, error) {
	proofDigest := sha256.Sum256([]byte(a.ZKPProof))
	return json.Marshal(struct {
		Protocol            string `json:"protocol"`
		Action              string `json:"action"`
		DID                 string `json:"did"`
		ChallengeID         string `json:"challenge_id"`
		ChallengeNonce      string `json:"challenge_nonce"`
		Issuer              string `json:"issuer"`
		Scope               string `json:"scope"`
		RevocationRoot      string `json:"revocation_root"`
		ZKPProofSHA256      string `json:"zkp_proof_sha256"`
		ZKPCircuitVersion   string `json:"zkp_circuit_version"`
		VerificationKeyHash string `json:"verification_key_hash"`
	}{
		Protocol:            "elix-natural-person-card-issuance-v1",
		Action:              "issue",
		DID:                 a.DID,
		ChallengeID:         a.ChallengeID,
		ChallengeNonce:      a.ChallengeNonce,
		Issuer:              a.ChallengeIssuer,
		Scope:               a.ChallengeScope,
		RevocationRoot:      a.RevocationRoot,
		ZKPProofSHA256:      hex.EncodeToString(proofDigest[:]),
		ZKPCircuitVersion:   a.ZKPCircuitVersion,
		VerificationKeyHash: a.VerificationKeyHash,
	})
}

type NaturalPersonCardChallenge struct {
	ID, DID, NonceHash, Issuer, Scope                   string
	CircuitVersion, VerificationKeyHash, RevocationRoot string
	ExpiresAt                                           time.Time
	ConsumedAt                                          *time.Time
}

type NaturalPersonCardChallengeStore interface {
	PutNaturalPersonCardChallenge(NaturalPersonCardChallenge) error
	GetNaturalPersonCardChallenge(string, time.Time) (NaturalPersonCardChallenge, error)
	ConsumeNaturalPersonCardChallenge(id, did, nonceHash string, now time.Time) error
}

type MemoryNaturalPersonCardChallengeStore struct {
	mu sync.Mutex
	m  map[string]NaturalPersonCardChallenge
}

func NewMemoryNaturalPersonCardChallengeStore() *MemoryNaturalPersonCardChallengeStore {
	return &MemoryNaturalPersonCardChallengeStore{m: make(map[string]NaturalPersonCardChallenge)}
}

func (s *MemoryNaturalPersonCardChallengeStore) PutNaturalPersonCardChallenge(c NaturalPersonCardChallenge) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, exists := s.m[c.ID]; exists {
		return ErrInvalidNaturalPersonCardChallenge
	}
	s.m[c.ID] = c
	return nil
}

func (s *MemoryNaturalPersonCardChallengeStore) GetNaturalPersonCardChallenge(id string, now time.Time) (NaturalPersonCardChallenge, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, ok := s.m[id]
	if !ok || c.ConsumedAt != nil || !now.Before(c.ExpiresAt) {
		return NaturalPersonCardChallenge{}, ErrInvalidNaturalPersonCardChallenge
	}
	return c, nil
}

func (s *MemoryNaturalPersonCardChallengeStore) ConsumeNaturalPersonCardChallenge(id, did, nonceHash string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, ok := s.m[id]
	if !ok || c.ConsumedAt != nil || c.DID != did || c.NonceHash != nonceHash || !now.Before(c.ExpiresAt) {
		return ErrInvalidNaturalPersonCardChallenge
	}
	c.ConsumedAt = &now
	s.m[id] = c
	return nil
}

type PostgresNaturalPersonCardChallengeStore struct{ pool *pgxpool.Pool }

func NewPostgresNaturalPersonCardChallengeStore(pool *pgxpool.Pool) *PostgresNaturalPersonCardChallengeStore {
	return &PostgresNaturalPersonCardChallengeStore{pool: pool}
}

func (s *PostgresNaturalPersonCardChallengeStore) PutNaturalPersonCardChallenge(c NaturalPersonCardChallenge) error {
	_, err := s.pool.Exec(context.Background(), `INSERT INTO natural_person_card_challenges
		(id,did,nonce_hash,issuer,scope,circuit_version,verification_key_hash,revocation_root,expires_at)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
		c.ID, c.DID, c.NonceHash, c.Issuer, c.Scope, c.CircuitVersion,
		c.VerificationKeyHash, c.RevocationRoot, c.ExpiresAt)
	return err
}

func (s *PostgresNaturalPersonCardChallengeStore) GetNaturalPersonCardChallenge(id string, now time.Time) (NaturalPersonCardChallenge, error) {
	var c NaturalPersonCardChallenge
	err := s.pool.QueryRow(context.Background(), `SELECT id,did,nonce_hash,issuer,scope,circuit_version,
		verification_key_hash,revocation_root,expires_at,consumed_at
		FROM natural_person_card_challenges
		WHERE id=$1 AND consumed_at IS NULL AND expires_at>$2`, id, now).Scan(
		&c.ID, &c.DID, &c.NonceHash, &c.Issuer, &c.Scope, &c.CircuitVersion,
		&c.VerificationKeyHash, &c.RevocationRoot, &c.ExpiresAt, &c.ConsumedAt)
	if err != nil {
		return NaturalPersonCardChallenge{}, ErrInvalidNaturalPersonCardChallenge
	}
	return c, nil
}

func (s *PostgresNaturalPersonCardChallengeStore) ConsumeNaturalPersonCardChallenge(id, did, nonceHash string, now time.Time) error {
	tag, err := s.pool.Exec(context.Background(), `UPDATE natural_person_card_challenges SET consumed_at=$4
		WHERE id=$1 AND did=$2 AND nonce_hash=$3 AND consumed_at IS NULL AND expires_at>$4`,
		id, did, nonceHash, now)
	if err != nil || tag.RowsAffected() != 1 {
		return ErrInvalidNaturalPersonCardChallenge
	}
	return nil
}

func newNaturalPersonCardChallenge(
	did, issuer, circuitVersion, verificationKeyHash, revocationRoot string,
	now time.Time,
) (NaturalPersonCardChallenge, string, error) {
	idRaw, nonceRaw := make([]byte, 16), make([]byte, 32)
	if _, err := rand.Read(idRaw); err != nil {
		return NaturalPersonCardChallenge{}, "", err
	}
	if _, err := rand.Read(nonceRaw); err != nil {
		return NaturalPersonCardChallenge{}, "", err
	}
	nonce := base64.RawURLEncoding.EncodeToString(nonceRaw)
	return NaturalPersonCardChallenge{
		ID:                  base64.RawURLEncoding.EncodeToString(idRaw),
		DID:                 did,
		NonceHash:           hashNaturalPersonCardNonce(nonce),
		Issuer:              issuer,
		Scope:               naturalPersonCardScope,
		CircuitVersion:      circuitVersion,
		VerificationKeyHash: verificationKeyHash,
		RevocationRoot:      revocationRoot,
		ExpiresAt:           now.Add(naturalPersonCardChallengeTTL),
	}, nonce, nil
}

func hashNaturalPersonCardNonce(nonce string) string {
	sum := sha256.Sum256([]byte(nonce))
	return hex.EncodeToString(sum[:])
}

func naturalPersonCardChallengeBinding(proof NaturalPersonCardProof) string {
	payload, _ := json.Marshal(struct {
		ChallengeID         string `json:"challenge_id"`
		ChallengeNonce      string `json:"challenge_nonce"`
		DID                 string `json:"did"`
		Issuer              string `json:"issuer"`
		Scope               string `json:"scope"`
		CircuitVersion      string `json:"circuit_version"`
		VerificationKeyHash string `json:"verification_key_hash"`
		RevocationRoot      string `json:"revocation_root"`
	}{
		proof.ChallengeID, proof.ChallengeNonce, proof.DID, proof.ChallengeIssuer,
		proof.ChallengeScope, proof.ZKPCircuitVersion, proof.VerificationKeyHash,
		proof.RevocationRoot,
	})
	digest := sha256.Sum256(payload)
	return hex.EncodeToString(digest[:])
}

func (v *HTTPPassportDIDControlVerifier) VerifyNaturalPersonCardIssue(a NaturalPersonCardIssueAuthorization) error {
	payload, err := a.canonicalPayload()
	if err != nil {
		return errNaturalPersonCardDIDControl
	}
	publicKey, algorithm, err := v.resolveVerificationKey(a.DID)
	if err != nil || algorithm != "p256-sha256" {
		return errNaturalPersonCardDIDControl
	}
	signature, err := hex.DecodeString(a.SignatureHex)
	if err != nil || verifyPassportHolderSignature(publicKey, algorithm, payload, signature) != nil {
		return errNaturalPersonCardDIDControl
	}
	return nil
}

var _ NaturalPersonCardChallengeStore = (*MemoryNaturalPersonCardChallengeStore)(nil)
var _ NaturalPersonCardChallengeStore = (*PostgresNaturalPersonCardChallengeStore)(nil)
var _ NaturalPersonCardDIDControlVerifier = (*HTTPPassportDIDControlVerifier)(nil)
