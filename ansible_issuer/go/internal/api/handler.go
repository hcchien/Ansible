package api

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"

	"github.com/trisaura/ansible_issuer/internal/commitment"
	"github.com/trisaura/ansible_issuer/internal/metrics"
	"github.com/trisaura/ansible_issuer/internal/otp"
	"github.com/trisaura/ansible_issuer/internal/provider"
	"github.com/trisaura/ansible_issuer/internal/vc"
)

var (
	reDID = regexp.MustCompile(
		`^did:(` +
			`plc:[a-z2-7]{10,}|` +
			`elix:[a-z2-7]{26}|` +
			`key:z[1-9A-HJ-NP-Za-km-z]{40,120}|` +
			`web:[A-Za-z0-9._%:-]+` +
			`)$`,
	)
	reEmail                = regexp.MustCompile(`^[^@\s]+@[^@\s]+\.[^@\s]+$`)
	reNationality          = regexp.MustCompile(`^[A-Z]{3}$`)
	reNationalID           = regexp.MustCompile(`^[A-Z][0-9]{9}$`)
	rePersonhoodHash       = regexp.MustCompile(`^[A-Za-z0-9:_-]{16,128}$`)
	reTWPersonBindingInput = regexp.MustCompile(`^0x[0-9a-f]{64}$`)
	reSourceDigest         = regexp.MustCompile(`^[0-9a-f]{64}$`)
)

// Handler wires all VC HTTP endpoints.
type Handler struct {
	otpStore *otp.Store
	provider provider.TwIdentityProvider
	issuer   *vc.Issuer
	peppers  commitment.Set
	mockMode bool

	// adminToken, when non-empty, guards the internal revoke endpoint via a
	// bearer token. Empty means revocation is disabled (fail-closed).
	adminToken string

	twStore    provider.SessionStore
	twVerifier provider.ProofVerifier
	twAuthURL  string
	twTTL      time.Duration
	twCounters AuditCounters
	now        func() time.Time

	mobileMoicaStore     provider.SessionStore
	mobileMoicaBroker    provider.MobileMoicaRPBroker
	mobileMoicaEnabled   bool
	mobileMoicaApproval  provider.MobileMoicaApprovalConfig
	mobileMoicaReturnURL string
	mobileMoicaTTL       time.Duration

	passportVerifier   PassportBindingVerifier
	passportDIDControl PassportDIDControlVerifier
	passportChallenges PassportChallengeStore
	passportIssuerURL  string

	derivedChallenges       DerivedChallengeStore
	derivedIssuerURL        string
	derivedEnvelopeVerifier MyDataEnvelopeVerifier
	derivedDIDControl       DerivedDIDControlVerifier

	desktopCertificateVerifier   DesktopCertificateVerifier
	desktopCertificateChallenges DesktopCertificateChallengeStore
	desktopCertificateIssuerURL  string

	naturalPersonCardVerifier         NaturalPersonCardProofVerifier
	naturalPersonCardDIDControl       NaturalPersonCardDIDControlVerifier
	naturalPersonCardChallenges       NaturalPersonCardChallengeStore
	naturalPersonCardIssuerURL        string
	naturalPersonCardCircuitVersion   string
	naturalPersonCardVerificationKey  string
	naturalPersonCardRevocationRoot   string
	naturalPersonCardRevocationMaxAge time.Duration

	metrics *metrics.Registry
}

type TWProviderConfig struct {
	SessionStore provider.SessionStore
	Verifier     provider.ProofVerifier
	BaseAuthURL  string
	TTL          time.Duration
	Retention    time.Duration
	Counters     AuditCounters
}

type MobileMoicaRPConfig struct {
	Enabled   bool
	Store     provider.SessionStore
	Broker    provider.MobileMoicaRPBroker
	Approval  provider.MobileMoicaApprovalConfig
	ReturnURL string
	TTL       time.Duration
}

type DesktopCertificateConfig struct {
	Verifier   DesktopCertificateVerifier
	Challenges DesktopCertificateChallengeStore
	IssuerURL  string
}

type DerivedCredentialConfig struct {
	Challenges         DerivedChallengeStore
	IssuerURL          string
	EnvelopeVerifier   MyDataEnvelopeVerifier
	DIDControlVerifier DerivedDIDControlVerifier
}

func NewHandler(
	otpStore *otp.Store,
	prov provider.TwIdentityProvider,
	iss *vc.Issuer,
	peppers commitment.Set,
	mockMode bool,
) *Handler {
	return &Handler{
		otpStore: otpStore,
		provider: prov,
		issuer:   iss,
		peppers:  peppers,
		mockMode: mockMode,
		now:      time.Now,
		metrics:  metrics.NewRegistry(),
	}
}

// ConfigureAdmin sets the bearer token that guards internal endpoints (revoke).
// An empty token leaves those endpoints disabled (fail-closed).
func (h *Handler) ConfigureAdmin(token string) {
	h.adminToken = token
}

// Metrics exposes the issuer's metric registry (for the /metrics scrape target).
func (h *Handler) Metrics() *metrics.Registry {
	return h.metrics
}

// Register mounts all VC endpoints on mux.
//
// Every endpoint is wrapped with request counting (Phase 0 — observability
// baseline); /metrics serves the Prometheus exposition and is intentionally
// unwrapped so scrapes do not inflate the request series.
func (h *Handler) Register(mux *http.ServeMux) {
	if h.issuer != nil && h.issuer.SupportsDemoMembership() {
		mux.HandleFunc("GET /api/v1/demo/sample-membership", func(w http.ResponseWriter, r *http.Request) {
			card, err := h.issuer.DemoMembership()
			if err != nil {
				writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "sample_credential_unavailable"})
				return
			}
			writeJSON(w, http.StatusOK, card)
		})
	}
	// Some Cloud Run paths ending in z are reserved. Keep the legacy routes
	// for direct callers while exposing the same checks through safe aliases.
	mux.HandleFunc("GET /health", h.healthz)
	mux.HandleFunc("GET /ready", h.readyz)
	mux.HandleFunc("GET /healthz", h.healthz)
	mux.HandleFunc("GET /readyz", h.readyz)
	mux.HandleFunc("GET /metrics", h.metrics.Handler())
	mux.HandleFunc("GET /.well-known/did.json", h.didDocument)
	mux.HandleFunc("POST /api/v1/vc/request", h.instrument("vc_request", h.request))
	mux.HandleFunc("POST /api/v1/vc/issue", h.instrument("vc_issue", h.issue))
	mux.HandleFunc("GET /api/v1/vc/status/{id}", h.instrument("vc_status", h.status))
	mux.HandleFunc("POST /api/v1/internal/vc/revoke/{id}", h.instrument("vc_revoke", h.revoke))
	mux.HandleFunc("POST /api/v1/vc/tw/start", h.instrument("vc_tw_start", h.twStart))
	mux.HandleFunc("POST /api/v1/vc/tw/callback", h.instrument("vc_tw_callback", h.twCallback))
	mux.HandleFunc("GET /api/v1/vc/tw/status/{offer_id}", h.instrument("vc_tw_status", h.twStatus))
	mux.HandleFunc("POST /api/v1/vc/tw/issue", h.instrument("vc_tw_issue", h.twIssue))
	mux.HandleFunc("POST /api/v1/vc/mobilemoica/start", h.instrument("vc_mobilemoica_start", h.mobileMoicaStart))
	mux.HandleFunc("GET /api/v1/vc/mobilemoica/status/{offer_id}", h.instrument("vc_mobilemoica_status", h.mobileMoicaStatus))
	mux.HandleFunc("POST /api/v1/vc/mobilemoica/issue", h.instrument("vc_mobilemoica_issue", h.mobileMoicaIssue))
	mux.HandleFunc("POST /api/v1/vc/passport/issue", h.instrument("vc_passport_issue", h.passportIssue))
	mux.HandleFunc("POST /api/v1/vc/passport/challenges", h.instrument("vc_passport_challenge", h.passportChallenge))
	mux.HandleFunc("POST /api/v1/vc/derived/challenges", h.instrument("vc_derived_challenge", h.derivedCredentialChallenge))
	mux.HandleFunc("POST /api/v1/vc/derived/evidence", h.instrument("vc_derived_evidence", h.derivedCredentialEvidence))
	mux.HandleFunc("POST /api/v1/vc/desktop-certificate/challenges", h.instrument("vc_desktop_certificate_challenge", h.desktopCertificateChallenge))
	mux.HandleFunc("POST /api/v1/vc/desktop-certificate/attestations", h.instrument("vc_desktop_certificate_attestation", h.desktopCertificateAttestation))
	mux.HandleFunc("POST /api/v1/vc/natural-person-card/challenges", h.instrument("vc_natural_person_card_challenge", h.naturalPersonCardChallenge))
	mux.HandleFunc("POST /api/v1/vc/natural-person-card/issue", h.instrument("vc_natural_person_card_issue", h.naturalPersonCardIssue))
}

// instrument wraps a handler with request counting and error counting (4xx/5xx)
// keyed by a stable endpoint label.
func (h *Handler) instrument(endpoint string, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		h.metrics.IncRequest(endpoint)
		sw := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next(sw, r)
		if sw.status >= 400 {
			h.metrics.IncError(endpoint)
		}
	}
}

// statusRecorder captures the response status so the wrapper can classify
// errors without the handlers having to report them.
type statusRecorder struct {
	http.ResponseWriter
	status      int
	wroteHeader bool
}

func (s *statusRecorder) WriteHeader(code int) {
	if !s.wroteHeader {
		s.status = code
		s.wroteHeader = true
	}
	s.ResponseWriter.WriteHeader(code)
}

func (s *statusRecorder) Write(b []byte) (int, error) {
	s.wroteHeader = true
	return s.ResponseWriter.Write(b)
}

func (h *Handler) ConfigureTWProvider(config TWProviderConfig) {
	h.twStore = config.SessionStore
	h.twVerifier = config.Verifier
	h.twAuthURL = config.BaseAuthURL
	h.twTTL = config.TTL
	h.twCounters = config.Counters
	if h.twTTL <= 0 {
		h.twTTL = 5 * time.Minute
	}
	if h.now == nil {
		h.now = time.Now
	}
}

func (h *Handler) ConfigureMobileMoicaRP(config MobileMoicaRPConfig) {
	h.mobileMoicaEnabled = config.Enabled
	h.mobileMoicaStore = config.Store
	h.mobileMoicaBroker = config.Broker
	h.mobileMoicaApproval = config.Approval
	h.mobileMoicaReturnURL = config.ReturnURL
	h.mobileMoicaTTL = config.TTL
	if h.mobileMoicaReturnURL == "" {
		h.mobileMoicaReturnURL = "trisaura://mobilemoica/callback"
	}
	if h.mobileMoicaTTL <= 0 {
		h.mobileMoicaTTL = 5 * time.Minute
	}
	if h.now == nil {
		h.now = time.Now
	}
}

func (h *Handler) ConfigurePassport(config PassportConfig) {
	h.passportVerifier = config.Verifier
	h.passportDIDControl = config.DIDControlVerifier
	h.passportChallenges = config.Challenges
	h.passportIssuerURL = strings.TrimRight(config.IssuerURL, "/")
}

func (h *Handler) ConfigureDerivedCredential(config DerivedCredentialConfig) {
	h.derivedChallenges = config.Challenges
	h.derivedIssuerURL = strings.TrimRight(config.IssuerURL, "/")
	h.derivedEnvelopeVerifier = config.EnvelopeVerifier
	h.derivedDIDControl = config.DIDControlVerifier
}

func (h *Handler) derivedCredentialChallenge(w http.ResponseWriter, r *http.Request) {
	if !h.derivedCredentialConfigured() {
		writeError(w, http.StatusServiceUnavailable, "derived_challenge_unconfigured")
		return
	}
	var body struct {
		HolderDID      string `json:"holder_did"`
		SourceKind     string `json:"source_kind"`
		SourceDigest   string `json:"source_digest"`
		RequestedClaim string `json:"requested_claim"`
		Purpose        string `json:"purpose"`
		ConsentVersion string `json:"consent_version"`
	}
	if !decodeStrictJSON(w, r, &body) || !validateDID(w, body.HolderDID) {
		return
	}
	allowedPurpose := map[string]string{
		"ageOver18":           "prove_age_over_18",
		"nationalityVerified": "prove_nationality",
	}[body.RequestedClaim]
	if body.SourceKind != "mydata-household" ||
		!reSourceDigest.MatchString(body.SourceDigest) ||
		allowedPurpose == "" || body.Purpose != allowedPurpose ||
		body.ConsentVersion != "mydata-derived-v1" {
		writeError(w, http.StatusBadRequest, "unsupported_derived_request")
		return
	}
	bindingHash, err := derivedChallengeBindingHash(
		body.HolderDID, body.SourceKind, body.SourceDigest,
		body.RequestedClaim, body.Purpose, body.ConsentVersion,
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "derived_challenge_error")
		return
	}
	challenge, nonce, err := newDerivedChallenge(body.HolderDID, h.derivedIssuerURL, bindingHash, h.now())
	if err != nil || h.derivedChallenges.PutDerivedChallenge(challenge) != nil {
		writeError(w, http.StatusInternalServerError, "derived_challenge_error")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"challenge_id": challenge.ID, "nonce": nonce,
		"holder_did": body.HolderDID, "audience": challenge.Issuer,
		"expires_at":  challenge.ExpiresAt.UTC().Format(time.RFC3339),
		"source_kind": body.SourceKind, "source_digest": body.SourceDigest,
		"requested_claim": body.RequestedClaim, "purpose": body.Purpose,
		"consent_version": body.ConsentVersion,
	})
}

func (h *Handler) ConfigureDesktopCertificate(config DesktopCertificateConfig) {
	h.desktopCertificateVerifier = config.Verifier
	h.desktopCertificateChallenges = config.Challenges
	h.desktopCertificateIssuerURL = strings.TrimRight(config.IssuerURL, "/")
}

func (h *Handler) desktopCertificateChallenge(w http.ResponseWriter, r *http.Request) {
	if h.desktopCertificateVerifier == nil || h.desktopCertificateChallenges == nil || h.desktopCertificateIssuerURL == "" {
		writeError(w, http.StatusServiceUnavailable, "desktop_certificate_unconfigured")
		return
	}
	var body struct {
		DID string `json:"did"`
	}
	if !decodeJSON(w, r, &body) || !validateDID(w, body.DID) {
		return
	}
	challenge, nonce, err := newDesktopCertificateChallenge(body.DID, h.desktopCertificateIssuerURL, h.now())
	if err != nil || h.desktopCertificateChallenges.PutDesktopCertificateChallenge(challenge) != nil {
		writeError(w, http.StatusInternalServerError, "desktop_certificate_challenge_error")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"challenge_id": challenge.ID, "nonce": nonce, "issuer": challenge.Issuer, "scope": challenge.Scope, "expires_at": challenge.ExpiresAt.UTC().Format(time.RFC3339)})
}

func (h *Handler) desktopCertificateAttestation(w http.ResponseWriter, r *http.Request) {
	if h.desktopCertificateVerifier == nil || h.desktopCertificateChallenges == nil || h.desktopCertificateIssuerURL == "" {
		writeError(w, http.StatusServiceUnavailable, "desktop_certificate_unconfigured")
		return
	}
	var body struct {
		DID         string `json:"did"`
		ChallengeID string `json:"challenge_id"`
		Nonce       string `json:"nonce"`
		Attestation string `json:"attestation"`
	}
	if !decodeJSON(w, r, &body) || !validateDID(w, body.DID) || !validateRequired(w, body.ChallengeID) || !validateRequired(w, body.Nonce) || !validateRequired(w, body.Attestation) {
		return
	}
	challenge, err := h.desktopCertificateChallenges.GetDesktopCertificateChallenge(body.ChallengeID, h.now())
	if err != nil || challenge.DID != body.DID || challenge.NonceHash != hashDesktopCertificateNonce(body.Nonce) {
		writeError(w, http.StatusUnauthorized, "invalid_desktop_certificate_challenge")
		return
	}
	result, err := h.desktopCertificateVerifier.VerifyDesktopCertificate(DesktopCertificateAttestation{DID: body.DID, ChallengeID: challenge.ID, Nonce: body.Nonce, Issuer: challenge.Issuer, Scope: challenge.Scope, Attestation: body.Attestation})
	if err != nil || result.NationalIDBindingInput == "" {
		writeError(w, http.StatusUnauthorized, "invalid_desktop_certificate_attestation")
		return
	}
	if err := h.desktopCertificateChallenges.ConsumeDesktopCertificateChallenge(challenge.ID, body.DID, hashDesktopCertificateNonce(body.Nonce), h.now()); err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_desktop_certificate_challenge")
		return
	}
	// This exact domain is shared with the verified Mobile Moica / TW national
	// ID ceremony. It is deliberately not a certificate-serial commitment.
	commitments := h.peppers.ComputeAll(result.NationalIDBindingInput, vc.PersonhoodBindingTWNationalIDContext)
	if err := h.issuer.CheckDuplicate(commitments); err != nil {
		if errors.Is(err, vc.ErrDuplicateActiveCredential) {
			writeError(w, http.StatusConflict, "duplicate_active_credential")
			return
		}
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}
	credential, err := h.issuer.Issue(body.DID, []string{commitments[0]})
	if err != nil {
		if errors.Is(err, vc.ErrDuplicateActiveCredential) {
			writeError(w, http.StatusConflict, "duplicate_active_credential")
			return
		}
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}
	h.metrics.IncCredentialIssued("desktop_certificate")
	writeJSON(w, http.StatusOK, map[string]any{"vc": credential})
}

func (h *Handler) passportChallenge(w http.ResponseWriter, r *http.Request) {
	if h.passportChallenges == nil || h.passportIssuerURL == "" {
		writeError(w, http.StatusServiceUnavailable, "passport_challenge_unconfigured")
		return
	}
	var body struct {
		DID string `json:"did"`
	}
	if !decodeJSON(w, r, &body) || !validateDID(w, body.DID) {
		return
	}
	challenge, nonce, err := newPassportChallenge(body.DID, h.passportIssuerURL, h.now())
	if err != nil || h.passportChallenges.PutPassportChallenge(challenge) != nil {
		writeError(w, http.StatusInternalServerError, "passport_challenge_error")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"challenge_id":             challenge.ID,
		"nonce":                    nonce,
		"issuer":                   challenge.Issuer,
		"scope":                    challenge.Scope,
		"circuit_manifest_version": challenge.CircuitVersion,
		"expires_at":               challenge.ExpiresAt.UTC().Format(time.RFC3339),
	})
}

func (h *Handler) healthz(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"status": "ok"})
}

// didDocument serves the issuer's did:web DID document so external W3C verifiers
// can resolve the assertion key used in issued credential proofs.
func (h *Handler) didDocument(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, h.issuer.DIDDocument())
}

func (h *Handler) readyz(w http.ResponseWriter, r *http.Request) {
	if h.twStore == nil || h.twVerifier == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{
			"status":      "not_ready",
			"tw_provider": "unconfigured",
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"status":      "ready",
		"tw_provider": "configured",
	})
}

// POST /api/v1/vc/request — issue OTP for email verification.
func (h *Handler) request(w http.ResponseWriter, r *http.Request) {
	var body struct {
		DID   string `json:"did"`
		Email string `json:"email"`
	}
	if !decodeJSON(w, r, &body) {
		return
	}
	if !validateDID(w, body.DID) || !validateEmail(w, body.Email) {
		return
	}

	code, err := h.otpStore.Issue(body.DID, body.Email)
	if err != nil {
		log.Printf("error: otp issue failed endpoint=vc_request err=%v", err)
		writeError(w, http.StatusInternalServerError, "otp_store_error")
		return
	}

	resp := map[string]any{
		"status": "otp_sent",
		"hint":   "check your inbox for a 6-digit code",
	}
	if h.mockMode {
		resp["hint"] = "mock mode — use this OTP directly"
		resp["otp"] = code
	}
	writeJSON(w, http.StatusOK, resp)
}

// POST /api/v1/vc/issue — verify OTP and return a signed EmailCredential.
func (h *Handler) issue(w http.ResponseWriter, r *http.Request) {
	var body struct {
		DID   string `json:"did"`
		Email string `json:"email"`
		OTP   string `json:"otp"`
	}
	if !decodeJSON(w, r, &body) {
		return
	}
	if !validateDID(w, body.DID) || !validateEmail(w, body.Email) {
		return
	}
	if body.OTP == "" {
		writeError(w, http.StatusUnprocessableEntity, "missing_field")
		return
	}

	if err := h.otpStore.VerifyAndConsume(body.DID, body.Email, body.OTP); err != nil {
		switch {
		case errors.Is(err, otp.ErrExpiredOTP):
			writeError(w, http.StatusUnauthorized, "expired_otp")
		case errors.Is(err, otp.ErrTooManyAttempts):
			writeError(w, http.StatusTooManyRequests, "too_many_attempts")
		default:
			writeError(w, http.StatusUnauthorized, "invalid_otp")
		}
		return
	}

	credMap, err := h.issuer.IssueEmail(body.DID)
	if err != nil {
		log.Printf("error: email credential issuance failed endpoint=vc_issue err=%v", err)
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}

	h.metrics.IncCredentialIssued("email")
	writeJSON(w, http.StatusOK, map[string]any{"vc": credMap})
}

// GET /api/v1/vc/status/{id} — return credential status by hex ID suffix. The
// suffix is the last path segment of the credential id / credentialStatus URL.
func (h *Handler) status(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if id == "" {
		writeError(w, http.StatusBadRequest, "missing_id")
		return
	}
	credentialID := h.issuer.CredentialIDFromSuffix(id)
	status, ok := h.issuer.Status(credentialID)
	if !ok {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"id":      id,
		"status":  status.String(),
		"revoked": status == vc.StatusRevoked,
	})
}

// POST /api/v1/internal/vc/revoke/{id} — revoke a credential by hex ID suffix.
// Internal/admin-only: guarded by a bearer token and fail-closed when the token
// is unset. This is the operator-facing revocation path for compromised or
// mis-issued credentials; a real deployment fronts it with network policy too.
func (h *Handler) revoke(w http.ResponseWriter, r *http.Request) {
	if h.adminToken == "" {
		writeError(w, http.StatusServiceUnavailable, "revocation_unconfigured")
		return
	}
	if !h.authorizedAdmin(r) {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	id := r.PathValue("id")
	if id == "" {
		writeError(w, http.StatusBadRequest, "missing_id")
		return
	}
	credentialID := h.issuer.CredentialIDFromSuffix(id)
	if err := h.issuer.Revoke(credentialID); err != nil {
		if errors.Is(err, vc.ErrCredentialNotFound) {
			writeError(w, http.StatusNotFound, "not_found")
			return
		}
		log.Printf("error: credential revoke failed id_suffix=%s err=%v", id, err)
		writeError(w, http.StatusInternalServerError, "revoke_error")
		return
	}
	h.metrics.IncCredentialRevoked()
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "status": "revoked"})
}

// authorizedAdmin checks the Authorization: Bearer <token> header against the
// configured admin token in constant time.
func (h *Handler) authorizedAdmin(r *http.Request) bool {
	const prefix = "Bearer "
	header := r.Header.Get("Authorization")
	if !strings.HasPrefix(header, prefix) {
		return false
	}
	got := header[len(prefix):]
	return subtle.ConstantTimeCompare([]byte(got), []byte(h.adminToken)) == 1
}

func (h *Handler) twStart(w http.ResponseWriter, r *http.Request) {
	if !h.twConfigured(w) {
		return
	}

	var body struct {
		DID   string `json:"did"`
		Email string `json:"email"`
	}
	if !decodeJSON(w, r, &body) {
		return
	}
	if !validateDID(w, body.DID) || !validateEmail(w, body.Email) {
		return
	}

	offerID, err := randomToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "random_error")
		return
	}
	state, err := randomToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "random_error")
		return
	}
	expiresAt := h.now().Add(h.twTTL)
	if err := h.twStore.CreateAuthSession(provider.AuthSession{
		OfferID:   offerID,
		DID:       body.DID,
		Email:     body.Email,
		State:     state,
		ExpiresAt: expiresAt,
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "provider_session_error")
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"offer_id":          offerID,
		"state":             state,
		"authorization_url": authorizationURL(h.twAuthURL, offerID, state),
		"expires_at":        expiresAt.Format(time.RFC3339),
	})
}

func (h *Handler) twCallback(w http.ResponseWriter, r *http.Request) {
	if !h.twConfigured(w) {
		return
	}

	var callback map[string]string
	if !decodeJSON(w, r, &callback) {
		return
	}

	assertion, err := h.twVerifier.Verify(callback)
	if err != nil {
		h.writeProofError(w, err)
		return
	}

	session, err := h.twStore.ConsumeAuthState(assertion.State, assertion.ReplayID)
	if err != nil {
		h.writeSessionError(w, err)
		return
	}

	expiresAt := session.ExpiresAt
	if assertion.ExpiresAt.Before(expiresAt) {
		expiresAt = assertion.ExpiresAt
	}
	// Dual-check across the primary and any previous peppers while the raw
	// provider subject is still available, so a graceful pepper rotation does
	// not silently re-issue a second credential to an already-enrolled person.
	// The verified session persists only the primary commitment (element 0).
	comms := h.peppers.ComputeAll(assertion.ProviderSubject, assertion.AssuranceContext)
	if err := h.issuer.CheckDuplicate(comms); err != nil {
		if errors.Is(err, vc.ErrDuplicateActiveCredential) {
			writeError(w, http.StatusConflict, "duplicate_active_credential")
			return
		}
		log.Printf("error: duplicate check failed endpoint=vc_tw_callback err=%v", err)
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}
	comm := comms[0]
	if err := h.twStore.StoreVerifiedSession(provider.VerifiedSession{
		OfferID:           session.OfferID,
		DID:               session.DID,
		Email:             session.Email,
		SubjectCommitment: comm,
		VerifiedAt:        h.now(),
		ExpiresAt:         expiresAt,
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "provider_session_error")
		return
	}

	h.incrementAuditCounter("tw_callback_verified")
	writeJSON(w, http.StatusOK, map[string]any{"status": "verified", "offer_id": session.OfferID})
}

func (h *Handler) twStatus(w http.ResponseWriter, r *http.Request) {
	if !h.twConfigured(w) {
		return
	}

	offerID := r.PathValue("offer_id")
	if offerID == "" {
		writeError(w, http.StatusBadRequest, "missing_id")
		return
	}
	if _, err := h.twStore.GetVerifiedSession(offerID); err == nil {
		writeJSON(w, http.StatusOK, map[string]any{"status": "verified"})
		return
	}
	if store, ok := h.twStore.(interface {
		GetAuthSessionByOfferID(string) (provider.AuthSession, error)
	}); ok {
		if _, err := store.GetAuthSessionByOfferID(offerID); err == nil {
			writeJSON(w, http.StatusOK, map[string]any{"status": "pending"})
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"status": "not_found"})
}

func (h *Handler) twIssue(w http.ResponseWriter, r *http.Request) {
	if !h.twConfigured(w) {
		return
	}

	var body struct {
		DID     string `json:"did"`
		Email   string `json:"email"`
		OfferID string `json:"offer_id"`
	}
	if !decodeJSON(w, r, &body) {
		return
	}
	if !validateDID(w, body.DID) || !validateEmail(w, body.Email) {
		return
	}
	if body.OfferID == "" {
		writeError(w, http.StatusUnprocessableEntity, "missing_field")
		return
	}

	verified, err := h.twStore.ConsumeVerifiedSession(body.OfferID)
	if err != nil {
		if errors.Is(err, provider.ErrVerifiedNotFound) {
			writeError(w, http.StatusConflict, "provider_not_verified")
			return
		}
		writeError(w, http.StatusInternalServerError, "provider_session_error")
		return
	}
	if verified.DID != body.DID || verified.Email != body.Email {
		writeError(w, http.StatusUnauthorized, "state_mismatch")
		return
	}

	credMap, err := h.issuer.Issue(body.DID, []string{verified.SubjectCommitment})
	if err != nil {
		if errors.Is(err, vc.ErrDuplicateActiveCredential) {
			writeError(w, http.StatusConflict, "duplicate_active_credential")
			return
		}
		log.Printf("error: humanity credential issuance failed endpoint=vc_tw_issue err=%v", err)
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}

	h.metrics.IncCredentialIssued("email")
	writeJSON(w, http.StatusOK, map[string]any{"vc": credMap})
}

func (h *Handler) twConfigured(w http.ResponseWriter) bool {
	if h.twStore == nil || h.twVerifier == nil {
		writeError(w, http.StatusServiceUnavailable, "tw_provider_unconfigured")
		return false
	}
	return true
}

func (h *Handler) passportIssue(w http.ResponseWriter, r *http.Request) {
	if h.passportVerifier == nil {
		writeError(w, http.StatusServiceUnavailable, "passport_verifier_unconfigured")
		return
	}

	var body struct {
		DID            string `json:"did"`
		ChallengeID    string `json:"challenge_id"`
		ChallengeNonce string `json:"challenge_nonce"`
		Nationality    string `json:"nationality"`
		// Deprecated client field: current Wallet builds omit it and the verifier
		// derives the binding from the proof.  Retained briefly for wire-compatible
		// upgrade tests; it is never persisted or trusted.
		PassportNumberHash  string `json:"passport_number_hash"`
		ZKPProof            string `json:"zkp_proof"`
		ZKPCircuitVersion   string `json:"zkp_circuit_version"`
		VerificationKeyHash string `json:"verification_key_hash"`
		HolderSignature     string `json:"holder_signature"`
	}
	if !decodeJSON(w, r, &body) {
		return
	}
	var passportChallenge PassportChallenge
	if h.passportChallenges != nil {
		if body.ChallengeID == "" || body.ChallengeNonce == "" {
			writeError(w, http.StatusUnauthorized, "invalid_passport_challenge")
			return
		}
		var err error
		passportChallenge, err = h.passportChallenges.GetPassportChallenge(body.ChallengeID, h.now())
		if err != nil || passportChallenge.DID != body.DID ||
			passportChallenge.NonceHash != hashPassportNonce(body.ChallengeNonce) {
			writeError(w, http.StatusUnauthorized, "invalid_passport_challenge")
			return
		}
	}
	if !validateDID(w, body.DID) ||
		!validateNationality(w, body.Nationality) ||
		!validateRequired(w, body.ZKPProof) ||
		!validateRequired(w, body.ZKPCircuitVersion) ||
		!validateRequired(w, body.VerificationKeyHash) {
		return
	}
	// Production passport issuance must prove control of the DID in addition to
	// proving facts about the passport.  Keep legacy test/dev wiring possible
	// only when no verifier is configured; main.go refuses that configuration
	// whenever PASSPORT_VERIFIER_URL enables the endpoint.
	if h.passportDIDControl != nil {
		err := h.passportDIDControl.VerifyPassportIssue(PassportIssueAuthorization{
			DID:                 body.DID,
			ChallengeID:         body.ChallengeID,
			ChallengeNonce:      body.ChallengeNonce,
			ChallengeIssuer:     passportChallenge.Issuer,
			ChallengeScope:      passportChallenge.Scope,
			Nationality:         body.Nationality,
			ZKPProof:            body.ZKPProof,
			ZKPCircuitVersion:   body.ZKPCircuitVersion,
			VerificationKeyHash: body.VerificationKeyHash,
			SignatureHex:        body.HolderSignature,
		})
		if err != nil {
			writeError(w, http.StatusUnauthorized, "did_control_verification_failed")
			return
		}
	}

	binding, err := h.passportVerifier.VerifyPassportBinding(PassportBindingProof{
		DID:                 body.DID,
		ChallengeID:         body.ChallengeID,
		ChallengeNonce:      body.ChallengeNonce,
		ChallengeIssuer:     passportChallenge.Issuer,
		ChallengeScope:      passportChallenge.Scope,
		Nationality:         body.Nationality,
		PassportNumberHash:  body.PassportNumberHash,
		ZKPProof:            body.ZKPProof,
		ZKPCircuitVersion:   body.ZKPCircuitVersion,
		VerificationKeyHash: body.VerificationKeyHash,
	})
	if err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_passport_proof")
		return
	}
	personhoodBindingInput := binding.PersonhoodBindingInput
	if personhoodBindingInput == "" {
		personhoodBindingInput = binding.TWPersonBindingInput
	}
	if !reTWPersonBindingInput.MatchString(personhoodBindingInput) ||
		!rePersonhoodHash.MatchString(binding.PassportNumberHash) ||
		binding.Nationality != body.Nationality {
		writeError(w, http.StatusUnauthorized, "invalid_passport_proof")
		return
	}
	if h.passportChallenges != nil {
		if err := h.passportChallenges.ConsumePassportChallenge(
			body.ChallengeID, body.DID, hashPassportNonce(body.ChallengeNonce), h.now(),
		); err != nil {
			writeError(w, http.StatusUnauthorized, "invalid_passport_challenge")
			return
		}
	}

	personBindings := h.peppers.ComputeAll(
		personhoodBindingInput,
		vc.PersonhoodBindingPassportContext,
	)
	storedPersonBinding := personBindings[0]
	// During migration, a TW passport must also be checked under the former
	// domain separator so an existing active binding cannot enrol again.
	if binding.Nationality == "TWN" {
		legacyTWBindings := h.peppers.ComputeAll(
			personhoodBindingInput,
			vc.PersonhoodBindingTWNationalIDContext,
		)
		personBindings = append(
			personBindings,
			legacyTWBindings...,
		)
		// Persist the TW cross-method commitment so a later MobileMoica
		// ceremony detects the active passport credential as a duplicate.
		storedPersonBinding = legacyTWBindings[0]
	}
	if err := h.issuer.CheckDuplicate(personBindings); err != nil {
		if errors.Is(err, vc.ErrDuplicateActiveCredential) {
			writeError(w, http.StatusConflict, "personhood_already_bound")
			return
		}
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}
	credMap, err := h.issuer.IssuePassport(
		body.DID,
		binding.Nationality,
		storedPersonBinding,
		binding.PassportNumberHash,
		binding.AgeOver18,
	)
	if err != nil {
		if errors.Is(err, vc.ErrDuplicatePersonhoodBinding) {
			writeError(w, http.StatusConflict, "personhood_already_bound")
			return
		}
		log.Printf("error: passport credential issuance failed endpoint=vc_passport_issue err=%v", err)
		writeError(w, http.StatusInternalServerError, "issuance_error")
		return
	}

	h.metrics.IncCredentialIssued("passport")
	writeJSON(w, http.StatusOK, map[string]any{"credentials": credMap})
}

func validateNationality(w http.ResponseWriter, nationality string) bool {
	if !reNationality.MatchString(nationality) {
		writeError(w, http.StatusUnprocessableEntity, "invalid_nationality")
		return false
	}
	return true
}

func validatePersonhoodHash(w http.ResponseWriter, value, errorCode string) bool {
	if !rePersonhoodHash.MatchString(value) {
		writeError(w, http.StatusUnprocessableEntity, errorCode)
		return false
	}
	return true
}

func validateRequired(w http.ResponseWriter, value string) bool {
	if value == "" {
		writeError(w, http.StatusUnprocessableEntity, "missing_field")
		return false
	}
	return true
}

func (h *Handler) writeProofError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, provider.ErrMissingProviderProofValue):
		h.incrementAuditCounter("tw_callback_missing_provider_proof")
		writeError(w, http.StatusUnprocessableEntity, "missing_provider_proof")
	case errors.Is(err, provider.ErrProviderAudience), errors.Is(err, provider.ErrProviderSignature), errors.Is(err, provider.ErrProviderExpiry):
		h.incrementAuditCounter("tw_callback_invalid_provider_proof")
		writeError(w, http.StatusUnauthorized, "invalid_provider_proof")
	default:
		h.incrementAuditCounter("tw_callback_invalid_provider_proof")
		writeError(w, http.StatusUnauthorized, "invalid_provider_proof")
	}
}

func (h *Handler) writeSessionError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, provider.ErrReplay):
		h.incrementAuditCounter("tw_callback_replay")
		writeError(w, http.StatusConflict, "callback_replay")
	case errors.Is(err, provider.ErrStateNotFound):
		h.incrementAuditCounter("tw_callback_state_mismatch")
		writeError(w, http.StatusUnauthorized, "state_mismatch")
	case errors.Is(err, provider.ErrExpiredSessionState):
		h.incrementAuditCounter("tw_callback_expired_session")
		writeError(w, http.StatusUnauthorized, "expired_session")
	default:
		h.incrementAuditCounter("tw_callback_session_error")
		writeError(w, http.StatusInternalServerError, "provider_session_error")
	}
}

func (h *Handler) incrementAuditCounter(event string) {
	if h.twCounters != nil {
		h.twCounters.Increment(event)
	}
}

func decodeJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	if err := json.NewDecoder(r.Body).Decode(v); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json")
		return false
	}
	return true
}

func decodeStrictJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	decoder := json.NewDecoder(r.Body)
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(v); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json")
		return false
	}
	if err := decoder.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "invalid_json")
		return false
	}
	return true
}

func validateDID(w http.ResponseWriter, did string) bool {
	if did == "" {
		writeError(w, http.StatusUnprocessableEntity, "missing_field")
		return false
	}
	if !reDID.MatchString(did) {
		writeError(w, http.StatusUnprocessableEntity, "invalid_did")
		return false
	}
	return true
}

func validateEmail(w http.ResponseWriter, email string) bool {
	if email == "" {
		writeError(w, http.StatusUnprocessableEntity, "missing_field")
		return false
	}
	if !reEmail.MatchString(email) {
		writeError(w, http.StatusUnprocessableEntity, "invalid_email")
		return false
	}
	return true
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]any{"error": code})
}

func randomToken() (string, error) {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(b[:]), nil
}

func authorizationURL(baseURL, offerID, state string) string {
	u, err := url.Parse(baseURL)
	if err != nil {
		return baseURL
	}
	q := u.Query()
	q.Set("offer_id", offerID)
	q.Set("state", state)
	u.RawQuery = q.Encode()
	return u.String()
}
