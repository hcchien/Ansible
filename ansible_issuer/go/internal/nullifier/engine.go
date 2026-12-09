// Package nullifier implements the V3 Phase 2 isolated Verification & Nullifier
// Deduplication Engine (Constitution V2.0 Base Rules 3 & 5).
//
// Invariants:
//   - Raw phone numbers, passport numbers, and provider assertions are NEVER
//     persisted or logged; sensitive byte slices are zeroed in RAM immediately
//     after computing the domain-separated HMAC-SHA256 nullifier.
//   - Nullifiers are domain-separated:
//       HMAC-SHA256(pepper, "elix:nullifier:v1:" + source + ":" + normalizedID)
//   - Supports 1-number-1-account (Lv.1 SMS OTP) and 1-document-1-account
//     (Lv.2 Passport NFC / TW FidO) with an explicit 90-day transfer cooldown
//     and atomic old-account downgrade signal.
package nullifier

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"strings"
	"sync"
	"time"

	"github.com/trisaura/ansible_issuer/internal/commitment"
)

type Source string

const (
	SourceSMSOTP      Source = "sms_otp"
	SourceOAuthGoogle Source = "oauth_google"
	SourceOAuthGitHub Source = "oauth_github"
	SourcePassportNFC Source = "passport_nfc"
	SourceTWFido      Source = "tw_fido"
)

type Status string

const (
	StatusActive    Status = "active"
	StatusRevoked   Status = "revoked"
	StatusSuspended Status = "suspended"
)

const (
	TierLv1AntiBot  = 1
	TierLv1SMS      = 1
	TierLv2Document = 2

	DefaultLv2TransferCooldown = 90 * 24 * time.Hour
	DefaultLv1TransferCooldown = 30 * 24 * time.Hour
)

var (
	ErrInvalidInput           = errors.New("invalid_nullifier_input")
	ErrDuplicateBinding       = errors.New("nullifier_already_bound")
	ErrTransferCooldownActive = errors.New("transfer_cooldown_active")
	ErrBindingSuspended       = errors.New("binding_suspended")
	ErrNotFound               = errors.New("nullifier_not_found")
)

type Binding struct {
	NullifierHash     string    `json:"nullifier_hash"`
	Source            Source    `json:"source"`
	Tier              int       `json:"tier"`
	AccountID         string    `json:"account_id"`
	BoundAt           time.Time `json:"bound_at"`
	CooldownUntil     time.Time `json:"cooldown_until"`
	Status            Status    `json:"status"`
	PreviousAccountID string    `json:"previous_account_id,omitempty"`
	UpdatedAt         time.Time `json:"updated_at"`
}

type BindResult struct {
	Binding             Binding   `json:"binding"`
	AlreadyBound        bool      `json:"already_bound"`
	Transferred         bool      `json:"transferred"`
	DowngradedAccountID string    `json:"downgraded_account_id,omitempty"`
	CooldownUntil       time.Time `json:"cooldown_until"`
}

type CooldownError struct {
	CooldownUntil time.Time
}

func (e *CooldownError) Error() string { return ErrTransferCooldownActive.Error() }
func (e *CooldownError) Unwrap() error { return ErrTransferCooldownActive }

// Store persists verified_nullifiers inside the isolated Verification boundary.
type Store interface {
	FindByAnyHash(ctx context.Context, hashes []string) (*Binding, error)
	UpsertBinding(ctx context.Context, b Binding) error
	UpdateStatus(ctx context.Context, nullifierHash string, status Status, now time.Time) (*Binding, error)
}

// Engine executes domain-separated HMAC nullifier computation and lifecycle rules.
type Engine struct {
	peppers commitment.Set
	store   Store
	now     func() time.Time
}

func NewEngine(peppers commitment.Set, store Store) *Engine {
	return &Engine{
		peppers: peppers,
		store:   store,
		now:     func() time.Time { return time.Now().UTC() },
	}
}

func (e *Engine) WithClock(clock func() time.Time) *Engine {
	if clock != nil {
		e.now = clock
	}
	return e
}

// ComputeDomainNullifier computes a keyed, domain-separated, non-reversible
// nullifier and zeroes the working message buffer before returning.
func ComputeDomainNullifier(pepper string, source Source, normalizedID string) string {
	msg := []byte("elix:nullifier:v1:" + string(source) + ":" + normalizedID)
	defer clear(msg)
	mac := hmac.New(sha256.New, []byte(pepper))
	mac.Write(msg)
	return hex.EncodeToString(mac.Sum(nil))
}

// ComputeAllNullifiers computes nullifiers under the primary pepper plus any
// previous peppers for rotation-safe duplicate detection.
func (e *Engine) ComputeAllNullifiers(source Source, normalizedID string) []string {
	out := make([]string, 0, 1+len(e.peppers.Previous))
	out = append(out, ComputeDomainNullifier(e.peppers.Primary, source, normalizedID))
	for _, prev := range e.peppers.Previous {
		out = append(out, ComputeDomainNullifier(prev, source, normalizedID))
	}
	return out
}

// BindRaw computes the domain-separated nullifier from a normalized identifier
// in memory, zeroes the working bytes, and enforces duplicate / transfer rules.
func (e *Engine) BindRaw(
	ctx context.Context,
	source Source,
	tier int,
	normalizedID string,
	accountID string,
	allowTransfer bool,
) (BindResult, error) {
	normalizedID = strings.TrimSpace(normalizedID)
	accountID = strings.TrimSpace(accountID)
	if normalizedID == "" || accountID == "" || (tier != TierLv1SMS && tier != TierLv2Document) {
		return BindResult{}, ErrInvalidInput
	}
	hashes := e.ComputeAllNullifiers(source, normalizedID)
	return e.BindHashes(ctx, source, tier, hashes, accountID, allowTransfer)
}

// BindHashes binds pre-computed domain-separated nullifier hashes (primary at index 0).
func (e *Engine) BindHashes(
	ctx context.Context,
	source Source,
	tier int,
	hashes []string,
	accountID string,
	allowTransfer bool,
) (BindResult, error) {
	if len(hashes) == 0 || hashes[0] == "" || strings.TrimSpace(accountID) == "" {
		return BindResult{}, ErrInvalidInput
	}

	now := e.now()
	cooldown := DefaultLv2TransferCooldown
	if tier == TierLv1SMS {
		cooldown = DefaultLv1TransferCooldown
	}

	existing, err := e.store.FindByAnyHash(ctx, hashes)
	if err != nil {
		return BindResult{}, err
	}

	if existing != nil {
		switch existing.Status {
		case StatusSuspended:
			return BindResult{}, ErrBindingSuspended

		case StatusActive:
			if existing.AccountID == accountID {
				return BindResult{
					Binding:       *existing,
					AlreadyBound:  true,
					CooldownUntil: existing.CooldownUntil,
				}, nil
			}
			if !allowTransfer {
				return BindResult{}, ErrDuplicateBinding
			}
			if now.Before(existing.CooldownUntil) {
				return BindResult{}, &CooldownError{CooldownUntil: existing.CooldownUntil}
			}

			oldAccount := existing.AccountID
			transferred := Binding{
				NullifierHash:     existing.NullifierHash,
				Source:            source,
				Tier:              tier,
				AccountID:         accountID,
				BoundAt:           now,
				CooldownUntil:     now.Add(cooldown),
				Status:            StatusActive,
				PreviousAccountID: oldAccount,
				UpdatedAt:         now,
			}
			if err := e.store.UpsertBinding(ctx, transferred); err != nil {
				return BindResult{}, err
			}
			return BindResult{
				Binding:             transferred,
				Transferred:         true,
				DowngradedAccountID: oldAccount,
				CooldownUntil:       transferred.CooldownUntil,
			}, nil

		case StatusRevoked:
			// A revoked binding may be re-bound once cooldown has elapsed.
			if now.Before(existing.CooldownUntil) && existing.AccountID != accountID {
				return BindResult{}, &CooldownError{CooldownUntil: existing.CooldownUntil}
			}
		}
	}

	fresh := Binding{
		NullifierHash: hashes[0],
		Source:        source,
		Tier:          tier,
		AccountID:     accountID,
		BoundAt:       now,
		CooldownUntil: now.Add(cooldown),
		Status:        StatusActive,
		UpdatedAt:     now,
	}
	if err := e.store.UpsertBinding(ctx, fresh); err != nil {
		return BindResult{}, err
	}
	return BindResult{
		Binding:       fresh,
		CooldownUntil: fresh.CooldownUntil,
	}, nil
}

func (e *Engine) Revoke(ctx context.Context, nullifierHash string) (*Binding, error) {
	return e.store.UpdateStatus(ctx, strings.TrimSpace(nullifierHash), StatusRevoked, e.now())
}

func (e *Engine) Suspend(ctx context.Context, nullifierHash string) (*Binding, error) {
	return e.store.UpdateStatus(ctx, strings.TrimSpace(nullifierHash), StatusSuspended, e.now())
}

// MemoryStore is an in-memory thread-safe Store for tests and local dev.
type MemoryStore struct {
	mu       sync.RWMutex
	bindings map[string]Binding
}

func NewMemoryStore() *MemoryStore {
	return &MemoryStore{bindings: make(map[string]Binding)}
}

func (s *MemoryStore) FindByAnyHash(_ context.Context, hashes []string) (*Binding, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, h := range hashes {
		if b, ok := s.bindings[h]; ok {
			copyB := b
			return &copyB, nil
		}
	}
	return nil, nil
}

func (s *MemoryStore) UpsertBinding(_ context.Context, b Binding) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.bindings[b.NullifierHash] = b
	return nil
}

func (s *MemoryStore) UpdateStatus(_ context.Context, hash string, status Status, now time.Time) (*Binding, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	b, ok := s.bindings[hash]
	if !ok {
		return nil, ErrNotFound
	}
	b.Status = status
	b.UpdatedAt = now
	s.bindings[hash] = b
	copyB := b
	return &copyB, nil
}
