package nullifier

import (
	"context"
	"errors"
	"strings"
)

var (
	ErrPassportVerifierUnavailable = errors.New("passport_verifier_unavailable")
	ErrPassportProofInvalid        = errors.New("passport_proof_invalid")
)

// PassportVerificationRequest carries a de-walletized Lv.2 Passport NFC proof
// (preferring local ZKPassport proof envelope so raw chip/MRZ data never leaves
// the phone).
type PassportVerificationRequest struct {
	AccountID     string         `json:"account_id"`
	ProofEnvelope map[string]any `json:"proof_envelope"`
	AllowTransfer bool           `json:"allow_transfer"`
}

// PassportProofResult is the minimal output returned by the pinned ZKPassport
// verifier: validity + issuer-scoped unique identifier (never raw MRZ/name).
type PassportProofResult struct {
	Valid            bool
	ScopedIdentifier string
	Jurisdiction     string
}

// PassportProofVerifier delegates cryptographic proof verification to the
// pinned `ansible_zkpassport_verifier` service (or test double).
type PassportProofVerifier interface {
	VerifyProof(ctx context.Context, accountID string, proofEnvelope map[string]any) (PassportProofResult, error)
}

// PassportService verifies Lv.2 Passport NFC proofs without a VC Wallet mental
// model and binds a domain-separated nullifier with a 90-day transfer cooldown.
type PassportService struct {
	engine   *Engine
	verifier PassportProofVerifier
}

func NewPassportService(engine *Engine, verifier PassportProofVerifier) *PassportService {
	return &PassportService{engine: engine, verifier: verifier}
}

func (s *PassportService) VerifyAndBind(ctx context.Context, req PassportVerificationRequest) (BindResult, error) {
	accountID := strings.TrimSpace(req.AccountID)
	if accountID == "" || len(req.ProofEnvelope) == 0 {
		return BindResult{}, ErrInvalidInput
	}
	if s.verifier == nil {
		return BindResult{}, ErrPassportVerifierUnavailable
	}

	result, err := s.verifier.VerifyProof(ctx, accountID, req.ProofEnvelope)
	if err != nil {
		return BindResult{}, err
	}
	if !result.Valid || strings.TrimSpace(result.ScopedIdentifier) == "" {
		return BindResult{}, ErrPassportProofInvalid
	}

	idBytes := []byte(result.ScopedIdentifier)
	defer clear(idBytes)

	return s.engine.BindRaw(
		ctx,
		SourcePassportNFC,
		TierLv2Document,
		result.ScopedIdentifier,
		accountID,
		req.AllowTransfer,
	)
}
