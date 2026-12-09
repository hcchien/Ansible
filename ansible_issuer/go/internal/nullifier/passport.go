package nullifier

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"strings"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	ErrPassportVerifierUnavailable = errors.New("passport_verifier_unavailable")
	ErrPassportProofInvalid        = errors.New("passport_proof_invalid")
	ErrPassportChallengeInvalid    = errors.New("invalid_passport_challenge")
)

const (
	AttrTWNCitizen = "twn_citizen"
	AttrAge18Plus  = "age_18_plus"

	PassportChallengeTTL   = 15 * time.Minute
	PassportScope          = "elix-passport-personhood-v1"
	PassportCircuitVersion = "0.20.0"
)

// PassportChallenge represents a single-use server challenge bound to an
// account DID for ZKPassport UltraHonk proof generation.
type PassportChallenge struct {
	ChallengeID    string    `json:"challenge_id"`
	DID            string    `json:"did,omitempty"`
	Nonce          string    `json:"nonce,omitempty"`
	NonceHash      string    `json:"-"`
	Issuer         string    `json:"issuer"`
	Scope          string    `json:"scope"`
	CircuitVersion string    `json:"circuit_version"`
	ExpiresAt      time.Time `json:"expires_at"`
}

// PassportChallengeStore stores and atomically consumes single-use passport
// challenges (reusing the issuer's `passport_challenges` table in Postgres).
type PassportChallengeStore interface {
	PutChallenge(ctx context.Context, c PassportChallenge) error
	ConsumeChallenge(ctx context.Context, id, did, nonceHash string, now time.Time) (PassportChallenge, error)
}

type MemoryPassportChallengeStore struct {
	mu    sync.Mutex
	items map[string]PassportChallenge
}

func NewMemoryPassportChallengeStore() *MemoryPassportChallengeStore {
	return &MemoryPassportChallengeStore{items: make(map[string]PassportChallenge)}
}

func (s *MemoryPassportChallengeStore) PutChallenge(_ context.Context, c PassportChallenge) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, exists := s.items[c.ChallengeID]; exists {
		return ErrPassportChallengeInvalid
	}
	s.items[c.ChallengeID] = c
	return nil
}

func (s *MemoryPassportChallengeStore) ConsumeChallenge(_ context.Context, id, did, nonceHash string, now time.Time) (PassportChallenge, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, ok := s.items[id]
	if !ok || c.DID != did || c.NonceHash != nonceHash || !now.Before(c.ExpiresAt) {
		return PassportChallenge{}, ErrPassportChallengeInvalid
	}
	delete(s.items, id)
	return c, nil
}

type PostgresPassportChallengeStore struct {
	pool *pgxpool.Pool
}

func NewPostgresPassportChallengeStore(pool *pgxpool.Pool) *PostgresPassportChallengeStore {
	return &PostgresPassportChallengeStore{pool: pool}
}

func (s *PostgresPassportChallengeStore) PutChallenge(ctx context.Context, c PassportChallenge) error {
	_, err := s.pool.Exec(ctx, `INSERT INTO passport_challenges
		(id, did, nonce_hash, issuer, scope, circuit_version, expires_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7)`,
		c.ChallengeID, c.DID, c.NonceHash, c.Issuer, c.Scope, c.CircuitVersion, c.ExpiresAt)
	return err
}

func (s *PostgresPassportChallengeStore) ConsumeChallenge(ctx context.Context, id, did, nonceHash string, now time.Time) (PassportChallenge, error) {
	var c PassportChallenge
	err := s.pool.QueryRow(ctx, `UPDATE passport_challenges SET consumed_at = $4
		WHERE id = $1 AND did = $2 AND nonce_hash = $3 AND consumed_at IS NULL AND expires_at > $4
		RETURNING id, did, nonce_hash, issuer, scope, circuit_version, expires_at`,
		id, did, nonceHash, now).Scan(
		&c.ChallengeID, &c.DID, &c.NonceHash, &c.Issuer, &c.Scope, &c.CircuitVersion, &c.ExpiresAt)
	if err != nil {
		return PassportChallenge{}, ErrPassportChallengeInvalid
	}
	return c, nil
}

// PassportVerificationRequest carries a de-walletized Lv.2 Passport NFC proof
// (preferring local ZKPassport proof envelope so raw chip/MRZ data never leaves
// the phone).
type PassportVerificationRequest struct {
	AccountID     string         `json:"account_id"`
	ProofEnvelope map[string]any `json:"proof_envelope"`
	AllowTransfer bool           `json:"allow_transfer"`
}

// PassportProofResult is the minimal output returned by the pinned ZKPassport
// verifier: validity, issuer-scoped unique identifier, and minimal boolean
// eligibility claims (never raw MRZ/name/passport number).
type PassportProofResult struct {
	Valid            bool
	ScopedIdentifier string
	Jurisdiction     string
	AgeOver18        bool
}

// PassportProofVerifier delegates cryptographic proof verification to the
// pinned `ansible_zkpassport_verifier` service (or test double).
type PassportProofVerifier interface {
	VerifyProof(ctx context.Context, accountID string, proofEnvelope map[string]any) (PassportProofResult, error)
}

// SilentCredentialIssuer optionally signs minimal-disclosure W3C VCs for V3.1's
// under-the-hood Silent Wallet on the client device (Credible Exit / external
// verifier portability) without storing them server-side.
type SilentCredentialIssuer interface {
	IssueSilentPassportCredentials(holderDID, nationality string, ageOver18 bool) ([]map[string]any, error)
}

// PassportBindResult combines the nullifier binding result with minimal boolean
// verified attributes (e.g. twn_citizen, age_18_plus) and optional Silent Wallet
// W3C credentials.
type PassportBindResult struct {
	BindResult
	VerifiedAttributes []string          `json:"verified_attributes"`
	SilentCredentials  []map[string]any  `json:"silent_credentials,omitempty"`
	ExpiresAt          *time.Time        `json:"expires_at,omitempty"`
	AttributeExpiresAt map[string]string `json:"attribute_expires_at,omitempty"`
}

// PassportService verifies Lv.2 Passport NFC proofs without a VC Wallet mental
// model, enforces single-use challenge consumption, binds a domain-separated
// nullifier with a 90-day transfer cooldown, derives minimal boolean
// attributes, and optionally issues Silent Wallet VCs.
type PassportService struct {
	engine       *Engine
	verifier     PassportProofVerifier
	silentIssuer SilentCredentialIssuer
	challenges   PassportChallengeStore
	issuerURL    string
	now          func() time.Time
}

func NewPassportService(engine *Engine, verifier PassportProofVerifier, silentIssuer ...SilentCredentialIssuer) *PassportService {
	var issuer SilentCredentialIssuer
	if len(silentIssuer) > 0 {
		issuer = silentIssuer[0]
	}
	return &PassportService{
		engine:       engine,
		verifier:     verifier,
		silentIssuer: issuer,
		now:          func() time.Time { return time.Now().UTC() },
	}
}

func (s *PassportService) WithChallenges(store PassportChallengeStore, issuerURL string) *PassportService {
	s.challenges = store
	s.issuerURL = strings.TrimSpace(issuerURL)
	return s
}

func (s *PassportService) IssueChallenge(ctx context.Context, accountID string) (PassportChallenge, error) {
	accountID = strings.TrimSpace(accountID)
	if accountID == "" {
		return PassportChallenge{}, ErrInvalidInput
	}
	if s.challenges == nil {
		return PassportChallenge{}, ErrPassportVerifierUnavailable
	}
	idRaw, nonceRaw := make([]byte, 16), make([]byte, 32)
	if _, err := rand.Read(idRaw); err != nil {
		return PassportChallenge{}, err
	}
	if _, err := rand.Read(nonceRaw); err != nil {
		return PassportChallenge{}, err
	}
	id := base64.RawURLEncoding.EncodeToString(idRaw)
	nonce := base64.RawURLEncoding.EncodeToString(nonceRaw)
	issuer := s.issuerURL
	if issuer == "" {
		issuer = "https://issuer.elix.cool"
	}
	c := PassportChallenge{
		ChallengeID:    id,
		DID:            accountID,
		Nonce:          nonce,
		NonceHash:      hashNonce(nonce),
		Issuer:         issuer,
		Scope:          PassportScope,
		CircuitVersion: PassportCircuitVersion,
		ExpiresAt:      s.now().Add(PassportChallengeTTL),
	}
	if err := s.challenges.PutChallenge(ctx, c); err != nil {
		return PassportChallenge{}, err
	}
	return c, nil
}

func (s *PassportService) VerifyAndBind(ctx context.Context, req PassportVerificationRequest) (PassportBindResult, error) {
	accountID := strings.TrimSpace(req.AccountID)
	if accountID == "" || len(req.ProofEnvelope) == 0 {
		return PassportBindResult{}, ErrInvalidInput
	}
	if s.verifier == nil {
		return PassportBindResult{}, ErrPassportVerifierUnavailable
	}

	envelope := make(map[string]any, len(req.ProofEnvelope)+4)
	for k, v := range req.ProofEnvelope {
		envelope[k] = v
	}

	if s.challenges != nil {
		challengeID := stringField(envelope, "challenge_id")
		challengeNonce := stringField(envelope, "challenge_nonce")
		if challengeID == "" || challengeNonce == "" {
			return PassportBindResult{}, ErrPassportChallengeInvalid
		}
		consumed, err := s.challenges.ConsumeChallenge(ctx, challengeID, accountID, hashNonce(challengeNonce), s.now())
		if err != nil {
			return PassportBindResult{}, ErrPassportChallengeInvalid
		}
		envelope["challenge_issuer"] = consumed.Issuer
		envelope["challenge_scope"] = consumed.Scope
		if stringField(envelope, "circuit_version") == "" {
			envelope["circuit_version"] = consumed.CircuitVersion
		}
	}

	result, err := s.verifier.VerifyProof(ctx, accountID, envelope)
	if err != nil {
		return PassportBindResult{}, err
	}
	if !result.Valid || strings.TrimSpace(result.ScopedIdentifier) == "" {
		return PassportBindResult{}, ErrPassportProofInvalid
	}

	idBytes := []byte(result.ScopedIdentifier)
	defer clear(idBytes)

	bound, err := s.engine.BindRaw(
		ctx,
		SourcePassportNFC,
		TierLv2Document,
		result.ScopedIdentifier,
		accountID,
		req.AllowTransfer,
	)
	if err != nil {
		return PassportBindResult{}, err
	}

	jurisdiction := strings.ToUpper(strings.TrimSpace(result.Jurisdiction))
	attrs := DeriveVerifiedAttributes(jurisdiction, result.AgeOver18)

	var silentCreds []map[string]any
	if s.silentIssuer != nil {
		creds, issueErr := s.silentIssuer.IssueSilentPassportCredentials(accountID, jurisdiction, result.AgeOver18)
		if issueErr == nil {
			silentCreds = creds
		}
	}

	expiresAt, attributeExpiresAt := qualificationExpiries(silentCreds)
	return PassportBindResult{
		BindResult:         bound,
		VerifiedAttributes: attrs,
		SilentCredentials:  silentCreds,
		ExpiresAt:          expiresAt,
		AttributeExpiresAt: attributeExpiresAt,
	}, nil
}

// Use issuer-created validity metadata, never a client-provided expiry. Login
// and session renewal do not issue these credentials or extend these timestamps.
func qualificationExpiries(credentials []map[string]any) (*time.Time, map[string]string) {
	var human *time.Time
	attrs := make(map[string]string)
	for _, credential := range credentials {
		raw, _ := credential["validUntil"].(string)
		until, err := time.Parse(time.RFC3339, raw)
		if err != nil {
			continue
		}
		types, _ := credential["type"].([]any)
		for _, typ := range types {
			switch typ {
			case "TrisAuraHumanityCredential":
				if human == nil || until.Before(*human) {
					t := until
					human = &t
				}
			case "NationalityCredential":
				attrs[AttrTWNCitizen] = until.Format(time.RFC3339)
			case "AgeOver18Credential":
				attrs[AttrAge18Plus] = until.Format(time.RFC3339)
			}
		}
	}
	return human, attrs
}

// DeriveVerifiedAttributes converts verified minimal passport claims into the
// canonical boolean attribute tags stored on the account (never raw PII).
func DeriveVerifiedAttributes(jurisdiction string, ageOver18 bool) []string {
	attrs := make([]string, 0, 2)
	if strings.EqualFold(strings.TrimSpace(jurisdiction), "TWN") {
		attrs = append(attrs, AttrTWNCitizen)
	}
	if ageOver18 {
		attrs = append(attrs, AttrAge18Plus)
	}
	return attrs
}

func hashNonce(nonce string) string {
	sum := sha256.Sum256([]byte(nonce))
	return hex.EncodeToString(sum[:])
}
