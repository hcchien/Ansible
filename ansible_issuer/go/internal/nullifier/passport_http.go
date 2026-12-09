package nullifier

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

// HTTPPassportProofVerifier wires V3.1 PassportService directly to the pinned
// `ansible-zkpassport-verifier` Cloud Run service (`/verify`) using Cloud Run
// workload IAM identity tokens when running on GCP.
type HTTPPassportProofVerifier struct {
	endpoint      string
	audience      string
	issuerURL     string
	client        *http.Client
	identityToken func(context.Context, string) (string, error)
}

func NewHTTPPassportProofVerifier(endpoint, issuerURL string, client *http.Client) (*HTTPPassportProofVerifier, error) {
	endpoint = strings.TrimRight(strings.TrimSpace(endpoint), "/")
	if endpoint == "" {
		return nil, errors.New("passport verifier endpoint is required")
	}
	if client == nil {
		client = &http.Client{Timeout: 120 * time.Second}
	}
	audience := strings.TrimRight(strings.TrimSpace(os.Getenv("PASSPORT_VERIFIER_AUDIENCE")), "/")
	if audience == "" {
		audience = endpoint
	}
	v := &HTTPPassportProofVerifier{
		endpoint:  endpoint,
		audience:  audience,
		issuerURL: strings.TrimSpace(issuerURL),
		client:    client,
	}
	if strings.TrimSpace(os.Getenv("K_SERVICE")) != "" {
		v.identityToken = fetchCloudRunIdentityToken
	}
	return v, nil
}

func (v *HTTPPassportProofVerifier) VerifyProof(
	ctx context.Context,
	accountID string,
	proofEnvelope map[string]any,
) (PassportProofResult, error) {
	if len(proofEnvelope) == 0 {
		return PassportProofResult{}, ErrPassportProofInvalid
	}

	// Accept either a wrapped envelope (`proof_envelope` key + metadata) or a
	// direct ZKPassport proof object.
	innerEnvelope := any(proofEnvelope)
	if nested, ok := proofEnvelope["proof_envelope"]; ok {
		innerEnvelope = nested
	}

	challengeID := stringField(proofEnvelope, "challenge_id")
	challengeNonce := stringField(proofEnvelope, "challenge_nonce")
	challengeIssuer := firstNonEmpty(stringField(proofEnvelope, "challenge_issuer"), v.issuerURL)
	challengeScope := firstNonEmpty(stringField(proofEnvelope, "challenge_scope"), PassportScope)
	nationality := strings.ToUpper(stringField(proofEnvelope, "nationality"))
	circuitVersion := firstNonEmpty(stringField(proofEnvelope, "circuit_version"), PassportCircuitVersion)

	reqBody := map[string]any{
		"proof_envelope":        innerEnvelope,
		"did":                   accountID,
		"challenge_id":          challengeID,
		"challenge_nonce":       challengeNonce,
		"challenge_issuer":      challengeIssuer,
		"challenge_scope":       challengeScope,
		"nationality":           nationality,
		"circuit_version":       circuitVersion,
		"verification_key_hash": stringField(proofEnvelope, "verification_key_hash"),
	}

	raw, err := json.Marshal(reqBody)
	if err != nil {
		return PassportProofResult{}, ErrPassportProofInvalid
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, v.endpoint+"/verify", bytes.NewReader(raw))
	if err != nil {
		return PassportProofResult{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	if v.identityToken != nil {
		token, err := v.identityToken(ctx, v.audience)
		if err != nil {
			return PassportProofResult{}, fmt.Errorf("%w: %v", ErrPassportVerifierUnavailable, err)
		}
		req.Header.Set("Authorization", "Bearer "+token)
	}

	resp, err := v.client.Do(req)
	if err != nil {
		return PassportProofResult{}, fmt.Errorf("%w: %v", ErrPassportVerifierUnavailable, err)
	}
	defer resp.Body.Close()

	limited, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return PassportProofResult{}, ErrPassportVerifierUnavailable
	}
	if resp.StatusCode >= 500 {
		return PassportProofResult{}, ErrPassportVerifierUnavailable
	}
	if resp.StatusCode != http.StatusOK {
		return PassportProofResult{}, ErrPassportProofInvalid
	}

	var verified struct {
		Verified               bool   `json:"verified"`
		ChallengeBinding       string `json:"challenge_binding"`
		Nationality            string `json:"nationality"`
		PersonhoodBindingInput string `json:"personhood_binding_input"`
		TWPersonBindingInput   string `json:"tw_person_binding_input"`
		PassportNumberHash     string `json:"passport_number_hash"`
		AgeOver18              bool   `json:"age_over_18"`
	}
	if err := json.Unmarshal(limited, &verified); err != nil || !verified.Verified {
		return PassportProofResult{}, ErrPassportProofInvalid
	}

	if challengeID != "" {
		expectedBinding := computePassportChallengeBinding(challengeID, challengeNonce, accountID, challengeIssuer, challengeScope)
		if verified.ChallengeBinding != expectedBinding {
			return PassportProofResult{}, ErrPassportProofInvalid
		}
	}
	if nationality != "" && !strings.EqualFold(verified.Nationality, nationality) {
		return PassportProofResult{}, ErrPassportProofInvalid
	}

	scopedID := firstNonEmpty(
		verified.PersonhoodBindingInput,
		verified.TWPersonBindingInput,
		verified.PassportNumberHash,
	)
	if scopedID == "" {
		return PassportProofResult{}, ErrPassportProofInvalid
	}

	return PassportProofResult{
		Valid:            true,
		ScopedIdentifier: scopedID,
		Jurisdiction:     strings.ToUpper(strings.TrimSpace(verified.Nationality)),
		AgeOver18:        verified.AgeOver18,
	}, nil
}

func computePassportChallengeBinding(challengeID, challengeNonce, did, issuer, scope string) string {
	payload, _ := json.Marshal(struct {
		ChallengeID    string `json:"challenge_id"`
		ChallengeNonce string `json:"challenge_nonce"`
		DID            string `json:"did"`
		Issuer         string `json:"issuer"`
		Scope          string `json:"scope"`
	}{challengeID, challengeNonce, did, issuer, scope})
	digest := sha256.Sum256(payload)
	return hex.EncodeToString(digest[:])
}

func stringField(m map[string]any, key string) string {
	val, ok := m[key]
	if !ok || val == nil {
		return ""
	}
	if s, ok := val.(string); ok {
		return strings.TrimSpace(s)
	}
	return ""
}

func firstNonEmpty(values ...string) string {
	for _, val := range values {
		if trimmed := strings.TrimSpace(val); trimmed != "" {
			return trimmed
		}
	}
	return ""
}

func fetchCloudRunIdentityToken(ctx context.Context, audience string) (string, error) {
	metadataURL := "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity" +
		"?audience=" + url.QueryEscape(audience) + "&format=full"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, metadataURL, nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("Metadata-Flavor", "Google")
	client := &http.Client{Timeout: 3 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 16<<10))
	token := strings.TrimSpace(string(raw))
	if err != nil || resp.StatusCode != http.StatusOK || len(strings.Split(token, ".")) != 3 {
		return "", errors.New("metadata identity token unavailable")
	}
	return token, nil
}
