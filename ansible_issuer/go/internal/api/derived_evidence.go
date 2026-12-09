package api

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"strings"
)

const (
	derivedEvidenceMediaType = "application/vnd.elix.mydata-evidence+zip"
	derivedEvidenceProtocol  = "elix-derived-evidence-v1"
)

var errDerivedDIDControl = errors.New("derived DID control verification failed")

type DerivedDIDControlVerifier interface {
	VerifyDIDSignature(did string, payload []byte, signatureHex string) error
}

type derivedEvidenceAuthorization struct {
	Protocol       string `json:"protocol"`
	Action         string `json:"action"`
	HolderDID      string `json:"holder_did"`
	ChallengeID    string `json:"challenge_id"`
	ChallengeNonce string `json:"challenge_nonce"`
	Audience       string `json:"audience"`
	SourceKind     string `json:"source_kind"`
	SourceDigest   string `json:"source_digest"`
	RequestedClaim string `json:"requested_claim"`
	Purpose        string `json:"purpose"`
	ConsentVersion string `json:"consent_version"`
}

func (a derivedEvidenceAuthorization) canonicalPayload() ([]byte, error) {
	return json.Marshal(a)
}

func (h *Handler) derivedCredentialConfigured() bool {
	return h.derivedChallenges != nil && h.derivedIssuerURL != "" &&
		h.derivedEnvelopeVerifier != nil && h.derivedDIDControl != nil
}

func (h *Handler) derivedCredentialEvidence(w http.ResponseWriter, r *http.Request) {
	if !h.derivedCredentialConfigured() {
		writeError(w, http.StatusServiceUnavailable, "derived_evidence_unconfigured")
		return
	}
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != derivedEvidenceMediaType {
		writeError(w, http.StatusUnsupportedMediaType, "unsupported_evidence_media_type")
		return
	}
	if r.ContentLength <= 0 || r.ContentLength > maxMyDataEvidenceBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "invalid_evidence_size")
		return
	}
	auth := derivedEvidenceAuthorization{
		Protocol:       derivedEvidenceProtocol,
		Action:         "submit_evidence",
		HolderDID:      strings.TrimSpace(r.Header.Get("X-Elix-Holder-DID")),
		ChallengeID:    strings.TrimSpace(r.Header.Get("X-Elix-Challenge-ID")),
		ChallengeNonce: strings.TrimSpace(r.Header.Get("X-Elix-Challenge-Nonce")),
		Audience:       strings.TrimSpace(r.Header.Get("X-Elix-Audience")),
		SourceKind:     strings.TrimSpace(r.Header.Get("X-Elix-Source-Kind")),
		SourceDigest:   strings.TrimSpace(r.Header.Get("X-Elix-Source-Digest")),
		RequestedClaim: strings.TrimSpace(r.Header.Get("X-Elix-Requested-Claim")),
		Purpose:        strings.TrimSpace(r.Header.Get("X-Elix-Purpose")),
		ConsentVersion: strings.TrimSpace(r.Header.Get("X-Elix-Consent-Version")),
	}
	signature := strings.TrimSpace(r.Header.Get("X-Elix-Holder-Signature"))
	if !validDerivedEvidenceAuthorization(auth, signature) {
		writeError(w, http.StatusBadRequest, "invalid_evidence_authorization")
		return
	}
	challenge, err := h.derivedChallenges.GetDerivedChallenge(auth.ChallengeID, h.now())
	if err != nil || challenge.DID != auth.HolderDID || challenge.Issuer != auth.Audience ||
		subtle.ConstantTimeCompare([]byte(challenge.NonceHash), []byte(hashDerivedNonce(auth.ChallengeNonce))) != 1 {
		writeError(w, http.StatusUnauthorized, "invalid_derived_challenge")
		return
	}
	bindingHash, err := derivedChallengeBindingHash(auth.HolderDID, auth.SourceKind, auth.SourceDigest, auth.RequestedClaim, auth.Purpose, auth.ConsentVersion)
	if err != nil || subtle.ConstantTimeCompare([]byte(challenge.BindingHash), []byte(bindingHash)) != 1 {
		writeError(w, http.StatusUnauthorized, "invalid_derived_challenge")
		return
	}
	payload, err := auth.canonicalPayload()
	if err != nil || h.derivedDIDControl.VerifyDIDSignature(auth.HolderDID, payload, signature) != nil {
		writeError(w, http.StatusUnauthorized, "invalid_evidence_authorization")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, maxMyDataEvidenceBytes)
	evidence, err := io.ReadAll(r.Body)
	if err != nil || int64(len(evidence)) != r.ContentLength {
		writeError(w, http.StatusBadRequest, "invalid_evidence_body")
		return
	}
	defer zeroBytes(evidence)
	digest := sha256.Sum256(evidence)
	if subtle.ConstantTimeCompare([]byte(hex.EncodeToString(digest[:])), []byte(auth.SourceDigest)) != 1 {
		writeError(w, http.StatusBadRequest, "evidence_digest_mismatch")
		return
	}
	if err := h.derivedChallenges.ConsumeDerivedChallenge(challenge.ID, auth.HolderDID, challenge.NonceHash, bindingHash, h.now()); err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_derived_challenge")
		return
	}
	result, err := h.derivedEnvelopeVerifier.VerifyMyDataEnvelope(r.Context(), evidence, auth.SourceDigest, h.now())
	if err != nil {
		writeError(w, http.StatusUnprocessableEntity, "invalid_government_evidence")
		return
	}
	verifiedAt := h.now().UTC()
	writeJSON(w, http.StatusOK, map[string]any{
		"session_id":         challenge.ID,
		"status":             "verified",
		"source_digest":      auth.SourceDigest,
		"verified_at":        verifiedAt.Format(timeRFC3339),
		"certificate_sha256": result.CertificateSHA256,
		"data_file_count":    result.DataFileCount,
	})
}

func validDerivedEvidenceAuthorization(auth derivedEvidenceAuthorization, signature string) bool {
	if !reDID.MatchString(auth.HolderDID) || !reSourceDigest.MatchString(auth.SourceDigest) ||
		auth.Protocol != derivedEvidenceProtocol || auth.Action != "submit_evidence" ||
		auth.SourceKind != "mydata-household" || auth.ConsentVersion != "mydata-derived-v1" ||
		len(auth.ChallengeID) == 0 || len(auth.ChallengeID) > 128 ||
		len(auth.ChallengeNonce) == 0 || len(auth.ChallengeNonce) > 128 ||
		len(auth.Audience) == 0 || len(auth.Audience) > 512 ||
		len(signature) == 0 || len(signature) > 1024 {
		return false
	}
	allowedPurpose := map[string]string{
		"ageOver18":           "prove_age_over_18",
		"nationalityVerified": "prove_nationality",
	}[auth.RequestedClaim]
	return allowedPurpose != "" && auth.Purpose == allowedPurpose
}

func zeroBytes(value []byte) {
	for index := range value {
		value[index] = 0
	}
}

const timeRFC3339 = "2006-01-02T15:04:05Z07:00"
