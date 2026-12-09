package api

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"sync"
	"time"
)

// DesktopCertificateVerifier is the production boundary between an untrusted
// desktop bridge and Issuer policy. Implementations must validate the pinned
// certificate chain, revocation state, and signature over the whole ceremony
// message before returning the issuer-private duplicate input.
type DesktopCertificateVerifier interface {
	VerifyDesktopCertificate(DesktopCertificateAttestation) (DesktopCertificateResult, error)
}

type DesktopCertificateAttestation struct {
	DID, ChallengeID, Nonce, Issuer, Scope, Attestation string
}

type DesktopCertificateResult struct {
	// NationalIDBindingInput is supplied only by an approved MOICA ICS-backed
	// verifier after it has authenticated the full national-ID relationship.
	// It is never returned to Wallet or included in a VC. Certificate serials,
	// subject DNs, public keys, and last-four-digit check values are forbidden
	// substitutes because they do not cross-bind a renewed card or mobile flow.
	NationalIDBindingInput string
}

type DesktopCertificateChallenge struct {
	ID, DID, NonceHash, Issuer, Scope string
	ExpiresAt                         time.Time
	ConsumedAt                        *time.Time
}

type DesktopCertificateChallengeStore interface {
	PutDesktopCertificateChallenge(DesktopCertificateChallenge) error
	GetDesktopCertificateChallenge(string, time.Time) (DesktopCertificateChallenge, error)
	ConsumeDesktopCertificateChallenge(id, did, nonceHash string, now time.Time) error
}

var ErrInvalidDesktopCertificateChallenge = errors.New("invalid_desktop_certificate_challenge")

const (
	desktopCertificateChallengeTTL = 5 * time.Minute
	desktopCertificateScope        = "elix-tw-natural-person-certificate-v1"
)

type MemoryDesktopCertificateChallengeStore struct {
	mu sync.Mutex
	m  map[string]DesktopCertificateChallenge
}

func NewMemoryDesktopCertificateChallengeStore() *MemoryDesktopCertificateChallengeStore {
	return &MemoryDesktopCertificateChallengeStore{m: make(map[string]DesktopCertificateChallenge)}
}
func (s *MemoryDesktopCertificateChallengeStore) PutDesktopCertificateChallenge(c DesktopCertificateChallenge) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.m[c.ID]; ok {
		return ErrInvalidDesktopCertificateChallenge
	}
	s.m[c.ID] = c
	return nil
}
func (s *MemoryDesktopCertificateChallengeStore) GetDesktopCertificateChallenge(id string, now time.Time) (DesktopCertificateChallenge, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, ok := s.m[id]
	if !ok || c.ConsumedAt != nil || !now.Before(c.ExpiresAt) {
		return DesktopCertificateChallenge{}, ErrInvalidDesktopCertificateChallenge
	}
	return c, nil
}
func (s *MemoryDesktopCertificateChallengeStore) ConsumeDesktopCertificateChallenge(id, did, nonceHash string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, ok := s.m[id]
	if !ok || c.ConsumedAt != nil || c.DID != did || c.NonceHash != nonceHash || !now.Before(c.ExpiresAt) {
		return ErrInvalidDesktopCertificateChallenge
	}
	c.ConsumedAt = &now
	s.m[id] = c
	return nil
}

func newDesktopCertificateChallenge(did, issuer string, now time.Time) (DesktopCertificateChallenge, string, error) {
	idRaw, nonceRaw := make([]byte, 16), make([]byte, 32)
	if _, err := rand.Read(idRaw); err != nil {
		return DesktopCertificateChallenge{}, "", err
	}
	if _, err := rand.Read(nonceRaw); err != nil {
		return DesktopCertificateChallenge{}, "", err
	}
	nonce := base64.RawURLEncoding.EncodeToString(nonceRaw)
	return DesktopCertificateChallenge{
		ID: base64.RawURLEncoding.EncodeToString(idRaw), DID: did,
		NonceHash: hashDesktopCertificateNonce(nonce), Issuer: issuer,
		Scope: desktopCertificateScope, ExpiresAt: now.Add(desktopCertificateChallengeTTL),
	}, nonce, nil
}
func hashDesktopCertificateNonce(nonce string) string {
	sum := sha256.Sum256([]byte(nonce))
	return hex.EncodeToString(sum[:])
}
