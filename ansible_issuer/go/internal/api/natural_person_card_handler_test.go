package api_test

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/trisaura/ansible_issuer/internal/api"
)

const (
	testNaturalPersonCardCircuit = "tp07_personhood_v1"
	testNaturalPersonCardVK      = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	testNaturalPersonCardRoot    = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
)

type naturalPersonCardVerifier struct {
	err       error
	stale     bool
	seenProof api.NaturalPersonCardProof
}

func (v *naturalPersonCardVerifier) VerifyNaturalPersonCardProof(proof api.NaturalPersonCardProof) (api.NaturalPersonCardProofResult, error) {
	v.seenProof = proof
	if v.err != nil {
		return api.NaturalPersonCardProofResult{}, v.err
	}
	checkedAt := time.Now().UTC()
	if v.stale {
		checkedAt = checkedAt.Add(-48 * time.Hour)
	}
	return api.NaturalPersonCardProofResult{
		VerifierScopedNullifier: "0x00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
		ChallengeBinding:        testNaturalPersonCardChallengeBinding(proof),
		RevocationRoot:          proof.RevocationRoot,
		RevocationCheckedAt:     checkedAt,
	}, nil
}

type naturalPersonCardDIDControl struct {
	err     error
	payload []byte
}

func (v *naturalPersonCardDIDControl) VerifyNaturalPersonCardIssue(a api.NaturalPersonCardIssueAuthorization) error {
	if v.err != nil || a.SignatureHex != "holder-signature" {
		return errors.New("invalid holder signature")
	}
	proofDigest := sha256.Sum256([]byte(a.ZKPProof))
	// The production implementation signs the same fields and represents the
	// opaque proof only by its digest.
	raw, _ := json.Marshal(struct {
		Protocol, Action, DID, ChallengeID, ChallengeNonce, Issuer, Scope      string
		RevocationRoot, ZKPProofSHA256, ZKPCircuitVersion, VerificationKeyHash string
	}{
		"elix-natural-person-card-issuance-v1", "issue", a.DID, a.ChallengeID,
		a.ChallengeNonce, a.ChallengeIssuer, a.ChallengeScope, a.RevocationRoot,
		hex.EncodeToString(proofDigest[:]), a.ZKPCircuitVersion, a.VerificationKeyHash,
	})
	v.payload = raw
	return nil
}

func configureNaturalPersonCard(h *api.Handler, verifier api.NaturalPersonCardProofVerifier, didControl api.NaturalPersonCardDIDControlVerifier) {
	h.ConfigureNaturalPersonCard(api.NaturalPersonCardConfig{
		Verifier: verifier, DIDControlVerifier: didControl,
		Challenges: api.NewMemoryNaturalPersonCardChallengeStore(),
		IssuerURL:  "https://issuer.elix.cool", CircuitVersion: testNaturalPersonCardCircuit,
		VerificationKeyHash: testNaturalPersonCardVK, RevocationRoot: testNaturalPersonCardRoot,
	})
}

func TestNaturalPersonCardIssuesMinimalVCWithoutRawIdentity(t *testing.T) {
	h := newTestHandler(t)
	verifier := &naturalPersonCardVerifier{}
	didControl := &naturalPersonCardDIDControl{}
	configureNaturalPersonCard(h, verifier, didControl)

	challengeResponse := call(h, http.MethodPost, "/api/v1/vc/natural-person-card/challenges", map[string]any{"did": testDID})
	if challengeResponse.Code != http.StatusCreated {
		t.Fatalf("challenge: %d %s", challengeResponse.Code, challengeResponse.Body)
	}
	challenge := bodyJSON(t, challengeResponse)
	proofEnvelope := map[string]any{"proof": "opaque-ultrahonk-proof", "publicInputs": []any{"bounded"}}
	request := map[string]any{
		"did": testDID, "challenge_id": challenge["challenge_id"],
		"challenge_nonce": challenge["nonce"], "zkp_proof": proofEnvelope,
		"zkp_circuit_version":   challenge["circuit_manifest_version"],
		"verification_key_hash": challenge["verification_key_hash"],
		"revocation_root":       challenge["revocation_root"], "holder_signature": "holder-signature",
	}
	issued := call(h, http.MethodPost, "/api/v1/vc/natural-person-card/issue", request)
	if issued.Code != http.StatusOK {
		t.Fatalf("issue: %d %s", issued.Code, issued.Body)
	}
	credential := bodyJSON(t, issued)["vc"].(map[string]any)
	subject := credential["credentialSubject"].(map[string]any)
	if subject["humanVerified"] != true || subject["assuranceMethod"] != "natural_person_card_nfc_zkp" || subject["disclosureModel"] != "zero_knowledge" {
		t.Fatalf("unexpected minimal credential: %#v", subject)
	}
	encoded, _ := json.Marshal(credential)
	for _, prohibited := range []string{"Z123000000", "nationalId", "certificateSubject", "certificateSerial", "cardSignature", "revocationRoot", "opaque-ultrahonk-proof"} {
		if strings.Contains(string(encoded), prohibited) {
			t.Fatalf("credential leaked %q: %s", prohibited, encoded)
		}
	}
	if strings.Contains(string(didControl.payload), "opaque-ultrahonk-proof") {
		t.Fatalf("holder authorization embedded raw proof: %s", didControl.payload)
	}
	if verifier.seenProof.DID != testDID || verifier.seenProof.ChallengeScope != "elix-tw-natural-person-card-personhood-v1" {
		t.Fatalf("verifier did not receive bound proof: %+v", verifier.seenProof)
	}

	replay := call(h, http.MethodPost, "/api/v1/vc/natural-person-card/issue", request)
	if replay.Code != http.StatusUnauthorized {
		t.Fatalf("replay: %d %s", replay.Code, replay.Body)
	}
}

func TestNaturalPersonCardAPIRejectsRawIdentityAndFailsClosed(t *testing.T) {
	h := newTestHandler(t)
	if got := call(h, http.MethodPost, "/api/v1/vc/natural-person-card/challenges", map[string]any{"did": testDID}); got.Code != http.StatusServiceUnavailable {
		t.Fatalf("unconfigured: %d %s", got.Code, got.Body)
	}
	configureNaturalPersonCard(h, &naturalPersonCardVerifier{}, &naturalPersonCardDIDControl{})
	for _, field := range []string{"national_id", "legal_name", "certificate", "card_signature"} {
		got := call(h, http.MethodPost, "/api/v1/vc/natural-person-card/challenges", map[string]any{"did": testDID, field: "raw-value"})
		if got.Code != http.StatusBadRequest {
			t.Fatalf("%s accepted: %d %s", field, got.Code, got.Body)
		}
	}
}

func TestNaturalPersonCardRejectsStaleRevocationEvidence(t *testing.T) {
	h := newTestHandler(t)
	configureNaturalPersonCard(h, &naturalPersonCardVerifier{stale: true}, &naturalPersonCardDIDControl{})
	challenge := bodyJSON(t, call(h, http.MethodPost, "/api/v1/vc/natural-person-card/challenges", map[string]any{"did": testDID}))
	got := call(h, http.MethodPost, "/api/v1/vc/natural-person-card/issue", map[string]any{
		"did": testDID, "challenge_id": challenge["challenge_id"], "challenge_nonce": challenge["nonce"],
		"zkp_proof": map[string]any{"proof": "opaque"}, "zkp_circuit_version": testNaturalPersonCardCircuit,
		"verification_key_hash": testNaturalPersonCardVK, "revocation_root": testNaturalPersonCardRoot,
		"holder_signature": "holder-signature",
	})
	if got.Code != http.StatusUnauthorized || bodyJSON(t, got)["error"] != "invalid_natural_person_card_proof" {
		t.Fatalf("stale revocation evidence: %d %s", got.Code, got.Body)
	}
}

func TestNaturalPersonCardRejectsRawWitnessInsideProofEnvelope(t *testing.T) {
	h := newTestHandler(t)
	configureNaturalPersonCard(h, &naturalPersonCardVerifier{}, &naturalPersonCardDIDControl{})
	challenge := bodyJSON(t, call(h, http.MethodPost, "/api/v1/vc/natural-person-card/challenges", map[string]any{"did": testDID}))
	got := call(h, http.MethodPost, "/api/v1/vc/natural-person-card/issue", map[string]any{
		"did": testDID, "challenge_id": challenge["challenge_id"], "challenge_nonce": challenge["nonce"],
		"zkp_proof":           map[string]any{"proof": "opaque", "private": map[string]any{"national_id": "Z123000000"}},
		"zkp_circuit_version": testNaturalPersonCardCircuit, "verification_key_hash": testNaturalPersonCardVK,
		"revocation_root": testNaturalPersonCardRoot, "holder_signature": "holder-signature",
	})
	if got.Code != http.StatusUnprocessableEntity || bodyJSON(t, got)["error"] != "raw_identity_field_forbidden" {
		t.Fatalf("raw witness: %d %s", got.Code, got.Body)
	}
}

func testNaturalPersonCardChallengeBinding(proof api.NaturalPersonCardProof) string {
	raw, _ := json.Marshal(struct {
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
		proof.ChallengeScope, proof.ZKPCircuitVersion, proof.VerificationKeyHash, proof.RevocationRoot,
	})
	digest := sha256.Sum256(raw)
	return hex.EncodeToString(digest[:])
}
