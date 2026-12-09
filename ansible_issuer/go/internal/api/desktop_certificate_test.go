package api_test

import (
	"errors"
	"net/http"
	"testing"

	"github.com/trisaura/ansible_issuer/internal/api"
)

type desktopCertificateVerifier struct {
	input string
	err   error
	seen  api.DesktopCertificateAttestation
}

func (v *desktopCertificateVerifier) VerifyDesktopCertificate(a api.DesktopCertificateAttestation) (api.DesktopCertificateResult, error) {
	v.seen = a
	if v.err != nil {
		return api.DesktopCertificateResult{}, v.err
	}
	return api.DesktopCertificateResult{NationalIDBindingInput: v.input}, nil
}

func TestDesktopCertificateFlowIssuesMinimalVCAndConsumesChallenge(t *testing.T) {
	h := newTestHandler(t)
	v := &desktopCertificateVerifier{input: "ics-verified-national-id-input"}
	h.ConfigureDesktopCertificate(api.DesktopCertificateConfig{
		Verifier: v, Challenges: api.NewMemoryDesktopCertificateChallengeStore(), IssuerURL: "https://issuer.example",
	})
	challenge := call(h, http.MethodPost, "/api/v1/vc/desktop-certificate/challenges", map[string]any{"did": testDID})
	if challenge.Code != http.StatusCreated {
		t.Fatalf("challenge: %d %s", challenge.Code, challenge.Body)
	}
	data := bodyJSON(t, challenge)
	issued := call(h, http.MethodPost, "/api/v1/vc/desktop-certificate/attestations", map[string]any{
		"did": testDID, "challenge_id": data["challenge_id"], "nonce": data["nonce"], "attestation": "opaque-bridge-envelope",
	})
	if issued.Code != http.StatusOK {
		t.Fatalf("issue: %d %s", issued.Code, issued.Body)
	}
	if v.seen.DID != testDID || v.seen.Issuer != "https://issuer.example" || v.seen.Scope == "" {
		t.Fatalf("challenge fields were not bound: %+v", v.seen)
	}
	vc := bodyJSON(t, issued)["vc"].(map[string]any)
	subject := vc["credentialSubject"].(map[string]any)
	for _, prohibited := range []string{"nationalId", "certificateSerial", "subjectCommitment", "ics-verified-national-id-input"} {
		if _, exists := subject[prohibited]; exists {
			t.Fatalf("VC leaked %s: %#v", prohibited, subject)
		}
	}
	replay := call(h, http.MethodPost, "/api/v1/vc/desktop-certificate/attestations", map[string]any{
		"did": testDID, "challenge_id": data["challenge_id"], "nonce": data["nonce"], "attestation": "opaque-bridge-envelope",
	})
	if replay.Code != http.StatusUnauthorized {
		t.Fatalf("replay: %d %s", replay.Code, replay.Body)
	}
}

func TestDesktopCertificateFailsClosed(t *testing.T) {
	h := newTestHandler(t)
	if got := call(h, http.MethodPost, "/api/v1/vc/desktop-certificate/challenges", map[string]any{"did": testDID}); got.Code != http.StatusServiceUnavailable {
		t.Fatalf("unconfigured: %d", got.Code)
	}
	v := &desktopCertificateVerifier{input: "ignored", err: errors.New("bad certificate")}
	h.ConfigureDesktopCertificate(api.DesktopCertificateConfig{Verifier: v, Challenges: api.NewMemoryDesktopCertificateChallengeStore(), IssuerURL: "https://issuer.example"})
	challenge := bodyJSON(t, call(h, http.MethodPost, "/api/v1/vc/desktop-certificate/challenges", map[string]any{"did": testDID}))
	got := call(h, http.MethodPost, "/api/v1/vc/desktop-certificate/attestations", map[string]any{"did": testDID, "challenge_id": challenge["challenge_id"], "nonce": challenge["nonce"], "attestation": "bad"})
	if got.Code != http.StatusUnauthorized {
		t.Fatalf("invalid attestation: %d %s", got.Code, got.Body)
	}
}
