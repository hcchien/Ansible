package api

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"testing"
	"time"
)

func TestHTTPNaturalPersonCardVerifierForwardsOnlyProofContract(t *testing.T) {
	proof := NaturalPersonCardProof{
		DID: "did:plc:abcdefghijklmnop", ChallengeID: "challenge-1", ChallengeNonce: "nonce-1",
		ChallengeIssuer: "https://issuer.example", ChallengeScope: naturalPersonCardScope,
		ZKPProof: `{"proof":"opaque"}`, ZKPCircuitVersion: "tp07_personhood_v1",
		VerificationKeyHash: "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		RevocationRoot:      "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
	}
	client := &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
		var body map[string]any
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Fatal(err)
		}
		if body["did"] != proof.DID || body["challenge_nonce"] != proof.ChallengeNonce || body["revocation_root"] != proof.RevocationRoot {
			t.Fatalf("missing proof binding: %#v", body)
		}
		for _, forbidden := range []string{"national_id", "certificate", "card_signature", "pin", "apdu"} {
			if _, exists := body[forbidden]; exists {
				t.Fatalf("verifier request leaked %s: %#v", forbidden, body)
			}
		}
		response, _ := json.Marshal(map[string]any{
			"verified":                  true,
			"challenge_binding":         naturalPersonCardChallengeBinding(proof),
			"verifier_scoped_nullifier": "0x00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
			"revocation_root":           proof.RevocationRoot,
			"revocation_checked_at":     time.Now().UTC().Format(time.RFC3339),
		})
		return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(bytes.NewReader(response)), Header: make(http.Header)}, nil
	})}
	verifier, err := NewHTTPNaturalPersonCardProofVerifier("https://verifier.example", "", client)
	if err != nil {
		t.Fatal(err)
	}
	result, err := verifier.VerifyNaturalPersonCardProof(proof)
	if err != nil {
		t.Fatal(err)
	}
	if result.VerifierScopedNullifier == "" || result.RevocationRoot != proof.RevocationRoot {
		t.Fatalf("unexpected verifier result: %+v", result)
	}
}

func TestHTTPNaturalPersonCardVerifierRejectsWrongBindingOrRoot(t *testing.T) {
	proof := NaturalPersonCardProof{
		DID: "did:plc:abcdefghijklmnop", ChallengeID: "challenge-1", ChallengeNonce: "nonce-1",
		ChallengeIssuer: "https://issuer.example", ChallengeScope: naturalPersonCardScope,
		ZKPProof: `{"proof":"opaque"}`, ZKPCircuitVersion: "tp07_personhood_v1",
		VerificationKeyHash: "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		RevocationRoot:      "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
	}
	client := &http.Client{Transport: roundTripFunc(func(*http.Request) (*http.Response, error) {
		response, _ := json.Marshal(map[string]any{
			"verified": true, "challenge_binding": "wrong",
			"verifier_scoped_nullifier": "0x00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
			"revocation_root":           "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
			"revocation_checked_at":     time.Now().UTC().Format(time.RFC3339),
		})
		return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(bytes.NewReader(response)), Header: make(http.Header)}, nil
	})}
	verifier, _ := NewHTTPNaturalPersonCardProofVerifier("https://verifier.example", "", client)
	if _, err := verifier.VerifyNaturalPersonCardProof(proof); err == nil {
		t.Fatal("wrong challenge binding and revocation root were accepted")
	}
}
