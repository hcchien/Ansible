package api

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/trisaura/ansible_issuer/internal/vc"
)

const defaultNaturalPersonCardRevocationMaxAge = 24 * time.Hour

type NaturalPersonCardConfig struct {
	Verifier            NaturalPersonCardProofVerifier
	DIDControlVerifier  NaturalPersonCardDIDControlVerifier
	Challenges          NaturalPersonCardChallengeStore
	IssuerURL           string
	CircuitVersion      string
	VerificationKeyHash string
	RevocationRoot      string
	RevocationMaxAge    time.Duration
}

func (h *Handler) ConfigureNaturalPersonCard(config NaturalPersonCardConfig) {
	h.naturalPersonCardVerifier = config.Verifier
	h.naturalPersonCardDIDControl = config.DIDControlVerifier
	h.naturalPersonCardChallenges = config.Challenges
	h.naturalPersonCardIssuerURL = strings.TrimRight(config.IssuerURL, "/")
	h.naturalPersonCardCircuitVersion = strings.TrimSpace(config.CircuitVersion)
	h.naturalPersonCardVerificationKey = strings.TrimSpace(config.VerificationKeyHash)
	h.naturalPersonCardRevocationRoot = strings.TrimSpace(config.RevocationRoot)
	h.naturalPersonCardRevocationMaxAge = config.RevocationMaxAge
	if h.naturalPersonCardRevocationMaxAge <= 0 {
		h.naturalPersonCardRevocationMaxAge = defaultNaturalPersonCardRevocationMaxAge
	}
}

func (h *Handler) naturalPersonCardConfigured() bool {
	return h.naturalPersonCardVerifier != nil &&
		h.naturalPersonCardDIDControl != nil &&
		h.naturalPersonCardChallenges != nil &&
		h.naturalPersonCardIssuerURL != "" &&
		h.naturalPersonCardCircuitVersion != "" &&
		reSHA256Identifier.MatchString(h.naturalPersonCardVerificationKey) &&
		reSHA256Identifier.MatchString(h.naturalPersonCardRevocationRoot)
}

func (h *Handler) naturalPersonCardChallenge(w http.ResponseWriter, r *http.Request) {
	if !h.naturalPersonCardConfigured() {
		writeError(w, http.StatusServiceUnavailable, "natural_person_card_unconfigured")
		return
	}
	var body struct {
		DID string `json:"did"`
	}
	if !decodeStrictJSON(w, r, &body) || !validateDID(w, body.DID) {
		return
	}
	challenge, nonce, err := newNaturalPersonCardChallenge(
		body.DID,
		h.naturalPersonCardIssuerURL,
		h.naturalPersonCardCircuitVersion,
		h.naturalPersonCardVerificationKey,
		h.naturalPersonCardRevocationRoot,
		h.now(),
	)
	if err != nil || h.naturalPersonCardChallenges.PutNaturalPersonCardChallenge(challenge) != nil {
		writeError(w, http.StatusInternalServerError, "natural_person_card_challenge_error")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"challenge_id":             challenge.ID,
		"nonce":                    nonce,
		"did":                      challenge.DID,
		"issuer":                   challenge.Issuer,
		"scope":                    challenge.Scope,
		"circuit_manifest_version": challenge.CircuitVersion,
		"verification_key_hash":    challenge.VerificationKeyHash,
		"revocation_root":          challenge.RevocationRoot,
		"expires_at":               challenge.ExpiresAt.UTC().Format(time.RFC3339),
	})
}

func (h *Handler) naturalPersonCardIssue(w http.ResponseWriter, r *http.Request) {
	if !h.naturalPersonCardConfigured() {
		writeError(w, http.StatusServiceUnavailable, "natural_person_card_unconfigured")
		return
	}
	var body struct {
		DID                 string          `json:"did"`
		ChallengeID         string          `json:"challenge_id"`
		ChallengeNonce      string          `json:"challenge_nonce"`
		ZKPProof            json.RawMessage `json:"zkp_proof"`
		ZKPCircuitVersion   string          `json:"zkp_circuit_version"`
		VerificationKeyHash string          `json:"verification_key_hash"`
		RevocationRoot      string          `json:"revocation_root"`
		HolderSignature     string          `json:"holder_signature"`
	}
	if !decodeStrictJSON(w, r, &body) {
		return
	}
	if !validateDID(w, body.DID) || !validateRequired(w, body.ChallengeID) ||
		!validateRequired(w, body.ChallengeNonce) || !validateRequired(w, body.HolderSignature) {
		return
	}
	if len(body.ZKPProof) == 0 || len(body.ZKPProof) > 1<<20 || !json.Valid(body.ZKPProof) {
		writeError(w, http.StatusUnprocessableEntity, "invalid_natural_person_card_proof")
		return
	}
	var proofValue map[string]any
	if json.Unmarshal(body.ZKPProof, &proofValue) != nil || proofValue == nil || containsRawCardWitnessField(proofValue) {
		writeError(w, http.StatusUnprocessableEntity, "raw_identity_field_forbidden")
		return
	}
	challenge, err := h.naturalPersonCardChallenges.GetNaturalPersonCardChallenge(body.ChallengeID, h.now())
	if err != nil || challenge.DID != body.DID ||
		challenge.NonceHash != hashNaturalPersonCardNonce(body.ChallengeNonce) ||
		challenge.CircuitVersion != body.ZKPCircuitVersion ||
		challenge.VerificationKeyHash != body.VerificationKeyHash ||
		challenge.RevocationRoot != body.RevocationRoot {
		writeError(w, http.StatusUnauthorized, "invalid_natural_person_card_challenge")
		return
	}
	proof := NaturalPersonCardProof{
		DID: body.DID, ChallengeID: body.ChallengeID, ChallengeNonce: body.ChallengeNonce,
		ChallengeIssuer: challenge.Issuer, ChallengeScope: challenge.Scope,
		ZKPProof: string(body.ZKPProof), ZKPCircuitVersion: body.ZKPCircuitVersion,
		VerificationKeyHash: body.VerificationKeyHash, RevocationRoot: body.RevocationRoot,
	}
	if err := h.naturalPersonCardDIDControl.VerifyNaturalPersonCardIssue(NaturalPersonCardIssueAuthorization{
		DID: proof.DID, ChallengeID: proof.ChallengeID, ChallengeNonce: proof.ChallengeNonce,
		ChallengeIssuer: proof.ChallengeIssuer, ChallengeScope: proof.ChallengeScope,
		ZKPProof: proof.ZKPProof, ZKPCircuitVersion: proof.ZKPCircuitVersion,
		VerificationKeyHash: proof.VerificationKeyHash, RevocationRoot: proof.RevocationRoot,
		SignatureHex: body.HolderSignature,
	}); err != nil {
		writeError(w, http.StatusUnauthorized, "did_control_verification_failed")
		return
	}
	result, err := h.naturalPersonCardVerifier.VerifyNaturalPersonCardProof(proof)
	now := h.now()
	if err != nil || result.ChallengeBinding != naturalPersonCardChallengeBinding(proof) ||
		result.RevocationRoot != challenge.RevocationRoot ||
		!reTWPersonBindingInput.MatchString(result.VerifierScopedNullifier) ||
		result.RevocationCheckedAt.After(now.Add(5*time.Minute)) ||
		now.Sub(result.RevocationCheckedAt) > h.naturalPersonCardRevocationMaxAge {
		writeError(w, http.StatusUnauthorized, "invalid_natural_person_card_proof")
		return
	}
	if err := h.naturalPersonCardChallenges.ConsumeNaturalPersonCardChallenge(
		challenge.ID, body.DID, hashNaturalPersonCardNonce(body.ChallengeNonce), now,
	); err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_natural_person_card_challenge")
		return
	}
	commitments := h.peppers.ComputeAll(result.VerifierScopedNullifier, vc.PersonhoodBindingTWNationalIDContext)
	credential, err := h.issuer.IssueNaturalPersonCardZKP(body.DID, commitments)
	if err != nil {
		if errors.Is(err, vc.ErrDuplicateActiveCredential) {
			writeError(w, http.StatusConflict, "personhood_already_bound")
			return
		}
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}
	h.metrics.IncCredentialIssued("natural_person_card_zkp")
	writeJSON(w, http.StatusOK, map[string]any{"vc": credential})
}

func containsRawCardWitnessField(value any) bool {
	switch typed := value.(type) {
	case map[string]any:
		for key, child := range typed {
			normalized := strings.NewReplacer("_", "", "-", "").Replace(strings.ToLower(key))
			switch normalized {
			case "nationalid", "legalname", "certificate", "certificateserial", "cardsignature", "pin", "apdu", "subjectdn":
				return true
			}
			if containsRawCardWitnessField(child) {
				return true
			}
		}
	case []any:
		for _, child := range typed {
			if containsRawCardWitnessField(child) {
				return true
			}
		}
	}
	return false
}
