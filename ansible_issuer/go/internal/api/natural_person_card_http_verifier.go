package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

// HTTPNaturalPersonCardProofVerifier delegates only cryptographic verification
// to a pinned runtime. Issuer keeps challenge consumption, DID control,
// duplicate prevention and credential issuance in its own boundary.
type HTTPNaturalPersonCardProofVerifier struct {
	endpoint      string
	audience      string
	client        *http.Client
	identityToken func(context.Context, string) (string, error)
}

func NewHTTPNaturalPersonCardProofVerifier(endpoint, audience string, client *http.Client) (*HTTPNaturalPersonCardProofVerifier, error) {
	endpoint = strings.TrimRight(strings.TrimSpace(endpoint), "/")
	audience = strings.TrimRight(strings.TrimSpace(audience), "/")
	if endpoint == "" {
		return nil, errors.New("natural-person-card verifier endpoint is required")
	}
	if audience == "" {
		audience = endpoint
	}
	if client == nil {
		client = &http.Client{Timeout: 120 * time.Second}
	}
	v := &HTTPNaturalPersonCardProofVerifier{endpoint: endpoint, audience: audience, client: client}
	if strings.TrimSpace(os.Getenv("K_SERVICE")) != "" {
		v.identityToken = cloudRunIdentityToken
	}
	return v, nil
}

func (v *HTTPNaturalPersonCardProofVerifier) VerifyNaturalPersonCardProof(proof NaturalPersonCardProof) (NaturalPersonCardProofResult, error) {
	if !json.Valid([]byte(proof.ZKPProof)) {
		return NaturalPersonCardProofResult{}, ErrInvalidNaturalPersonCardProof
	}
	payload := struct {
		ProofEnvelope       json.RawMessage `json:"proof_envelope"`
		DID                 string          `json:"did"`
		ChallengeID         string          `json:"challenge_id"`
		ChallengeNonce      string          `json:"challenge_nonce"`
		ChallengeIssuer     string          `json:"challenge_issuer"`
		ChallengeScope      string          `json:"challenge_scope"`
		CircuitVersion      string          `json:"circuit_version"`
		VerificationKeyHash string          `json:"verification_key_hash"`
		RevocationRoot      string          `json:"revocation_root"`
	}{
		json.RawMessage(proof.ZKPProof), proof.DID, proof.ChallengeID,
		proof.ChallengeNonce, proof.ChallengeIssuer, proof.ChallengeScope,
		proof.ZKPCircuitVersion, proof.VerificationKeyHash, proof.RevocationRoot,
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return NaturalPersonCardProofResult{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, v.endpoint+"/verify", bytes.NewReader(body))
	if err != nil {
		return NaturalPersonCardProofResult{}, err
	}
	req.Header.Set("content-type", "application/json")
	if v.identityToken != nil {
		token, err := v.identityToken(ctx, v.audience)
		if err != nil {
			return NaturalPersonCardProofResult{}, fmt.Errorf("natural-person-card verifier identity: %w", err)
		}
		req.Header.Set("authorization", "Bearer "+token)
	}
	resp, err := v.client.Do(req)
	if err != nil {
		return NaturalPersonCardProofResult{}, fmt.Errorf("natural-person-card verifier: %w", err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil || resp.StatusCode != http.StatusOK {
		return NaturalPersonCardProofResult{}, ErrInvalidNaturalPersonCardProof
	}
	var result struct {
		Verified                bool   `json:"verified"`
		ChallengeBinding        string `json:"challenge_binding"`
		VerifierScopedNullifier string `json:"verifier_scoped_nullifier"`
		RevocationRoot          string `json:"revocation_root"`
		RevocationCheckedAt     string `json:"revocation_checked_at"`
	}
	if json.Unmarshal(raw, &result) != nil || !result.Verified {
		return NaturalPersonCardProofResult{}, ErrInvalidNaturalPersonCardProof
	}
	checkedAt, err := time.Parse(time.RFC3339, result.RevocationCheckedAt)
	if err != nil || result.ChallengeBinding != naturalPersonCardChallengeBinding(proof) ||
		result.RevocationRoot != proof.RevocationRoot ||
		!reTWPersonBindingInput.MatchString(result.VerifierScopedNullifier) {
		return NaturalPersonCardProofResult{}, ErrInvalidNaturalPersonCardProof
	}
	return NaturalPersonCardProofResult{
		VerifierScopedNullifier: result.VerifierScopedNullifier,
		ChallengeBinding:        result.ChallengeBinding,
		RevocationRoot:          result.RevocationRoot,
		RevocationCheckedAt:     checkedAt.UTC(),
	}, nil
}

var _ NaturalPersonCardProofVerifier = (*HTTPNaturalPersonCardProofVerifier)(nil)
