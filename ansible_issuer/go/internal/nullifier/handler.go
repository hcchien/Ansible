package nullifier

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
)

// Handler exposes the V3 isolated Verification & Nullifier HTTP endpoints.
// Only Elix Core API (authenticated with ServiceToken) may invoke these routes.
// Responses NEVER include raw phone numbers, passport fields, or nullifier hashes.
type Handler struct {
	engine         *Engine
	sms            *SMSService
	oauth          *OAuthService
	passport       *PassportService
	serviceToken   string
	adminToken     string
	statusNotifier StatusNotifier
}

func NewHandler(engine *Engine, sms *SMSService, passport *PassportService, serviceToken, adminToken string) *Handler {
	return &Handler{
		engine:       engine,
		sms:          sms,
		passport:     passport,
		serviceToken: strings.TrimSpace(serviceToken),
		adminToken:   strings.TrimSpace(adminToken),
	}
}

func (h *Handler) WithOAuth(oauth *OAuthService) *Handler {
	h.oauth = oauth
	return h
}

func (h *Handler) WithStatusNotifier(notify StatusNotifier) *Handler {
	h.statusNotifier = notify
	return h
}

func (h *Handler) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v3/verify/oauth/start", h.withServiceAuth(h.handleOAuthStart))
	mux.HandleFunc("POST /api/v3/verify/oauth/complete", h.withServiceAuth(h.handleOAuthComplete))
	mux.HandleFunc("POST /api/v3/verify/sms/start", h.withServiceAuth(h.handleSMSStart))
	mux.HandleFunc("POST /api/v3/verify/sms/complete", h.withServiceAuth(h.handleSMSComplete))
	mux.HandleFunc("POST /api/v3/verify/passport/challenge", h.withServiceAuth(h.handlePassportChallenge))
	mux.HandleFunc("POST /api/v3/verify/passport/complete", h.withServiceAuth(h.handlePassportComplete))
	mux.HandleFunc("POST /api/v3/verify/nullifiers/revoke", h.withAdminAuth(h.handleRevoke))
}

func (h *Handler) handlePassportChallenge(w http.ResponseWriter, r *http.Request) {
	var req struct {
		AccountID string `json:"account_id"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	c, err := h.passport.IssueChallenge(r.Context(), req.AccountID)
	if err != nil {
		h.writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, c)
}

func (h *Handler) handleOAuthStart(w http.ResponseWriter, r *http.Request) {
	if h.oauth == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": "oauth_provider_unconfigured"})
		return
	}
	var req struct {
		Provider    string `json:"provider"`
		AccountID   string `json:"account_id"`
		RedirectURI string `json:"redirect_uri"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	res, err := h.oauth.Start(r.Context(), req.Provider, req.AccountID, req.RedirectURI)
	if err != nil {
		h.writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, res)
}

func (h *Handler) handleOAuthComplete(w http.ResponseWriter, r *http.Request) {
	if h.oauth == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": "oauth_provider_unconfigured"})
		return
	}
	var req struct {
		Provider      string `json:"provider"`
		AccountID     string `json:"account_id"`
		Code          string `json:"code"`
		State         string `json:"state"`
		RedirectURI   string `json:"redirect_uri"`
		AllowTransfer bool   `json:"allow_transfer"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	res, err := h.oauth.Complete(
		r.Context(),
		req.Provider,
		req.AccountID,
		req.Code,
		req.State,
		req.RedirectURI,
		req.AllowTransfer,
	)
	if err != nil {
		h.writeError(w, err)
		return
	}
	// Never return nullifier_hash or raw OAuth profile/email!
	writeJSON(w, http.StatusOK, map[string]any{
		"verified":              true,
		"source":                res.Binding.Source,
		"trust_tier":            res.Binding.Tier,
		"account_id":            res.Binding.AccountID,
		"already_bound":         res.AlreadyBound,
		"transferred":           res.Transferred,
		"downgraded_account_id": res.DowngradedAccountID,
		"cooldown_until":        res.CooldownUntil,
	})
}

func (h *Handler) handleSMSStart(w http.ResponseWriter, r *http.Request) {
	if !h.sms.Available() {
		h.writeError(w, ErrSMSUnavailable)
		return
	}
	var req struct {
		AccountID string `json:"account_id"`
		Phone     string `json:"phone"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	res, err := h.sms.Start(r.Context(), req.AccountID, req.Phone)
	if err != nil {
		h.writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, res)
}

func (h *Handler) handleSMSComplete(w http.ResponseWriter, r *http.Request) {
	if !h.sms.Available() {
		h.writeError(w, ErrSMSUnavailable)
		return
	}
	var req struct {
		ChallengeID   string `json:"challenge_id"`
		AccountID     string `json:"account_id"`
		Code          string `json:"code"`
		AllowTransfer bool   `json:"allow_transfer"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	res, err := h.sms.Complete(r.Context(), req.ChallengeID, req.AccountID, req.Code, req.AllowTransfer)
	if err != nil {
		h.writeError(w, err)
		return
	}
	// Never return nullifier_hash outside the isolated Verification Service boundary!
	writeJSON(w, http.StatusOK, map[string]any{
		"verified":              true,
		"source":                res.Binding.Source,
		"trust_tier":            res.Binding.Tier,
		"account_id":            res.Binding.AccountID,
		"already_bound":         res.AlreadyBound,
		"transferred":           res.Transferred,
		"downgraded_account_id": res.DowngradedAccountID,
		"cooldown_until":        res.CooldownUntil,
	})
}

func (h *Handler) handlePassportComplete(w http.ResponseWriter, r *http.Request) {
	var req PassportVerificationRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 256*1024)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	res, err := h.passport.VerifyAndBind(r.Context(), req)
	if err != nil {
		h.writeError(w, err)
		return
	}
	resp := map[string]any{
		"verified":              true,
		"source":                res.Binding.Source,
		"trust_tier":            res.Binding.Tier,
		"account_id":            res.Binding.AccountID,
		"already_bound":         res.AlreadyBound,
		"transferred":           res.Transferred,
		"downgraded_account_id": res.DowngradedAccountID,
		"cooldown_until":        res.CooldownUntil,
		"verified_attributes":   res.VerifiedAttributes,
		"expires_at":            res.ExpiresAt,
		"attribute_expires_at":  res.AttributeExpiresAt,
	}
	if len(res.SilentCredentials) > 0 {
		resp["silent_credentials"] = res.SilentCredentials
	}
	writeJSON(w, http.StatusOK, resp)
}

func (h *Handler) handleRevoke(w http.ResponseWriter, r *http.Request) {
	var req struct {
		NullifierHash string `json:"nullifier_hash"`
		Action        string `json:"action"` // "revoke" or "suspend"
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
		return
	}
	if req.Action != "revoke" && req.Action != "suspend" {
		writeJSON(w, http.StatusUnprocessableEntity, map[string]any{"error": "invalid_action"})
		return
	}
	current, findErr := h.engine.store.FindByAnyHash(r.Context(), []string{strings.TrimSpace(req.NullifierHash)})
	if findErr != nil {
		h.writeError(w, findErr)
		return
	}
	if current == nil {
		h.writeError(w, ErrNotFound)
		return
	}
	status := StatusRevoked
	if req.Action == "suspend" {
		status = StatusSuspended
	}
	// Invalidate Core authorization before acknowledging the issuer mutation.
	// If delivery or the later DB update fails, operators can retry safely. Never
	// report successful revocation while Core continues accepting that grant.
	if h.statusNotifier == nil || h.statusNotifier(r.Context(), *current, status) != nil {
		h.writeError(w, ErrStatusSyncUnavailable)
		return
	}
	var (
		b   *Binding
		err error
	)
	if req.Action == "suspend" {
		b, err = h.engine.Suspend(r.Context(), req.NullifierHash)
	} else {
		b, err = h.engine.Revoke(r.Context(), req.NullifierHash)
	}
	if err != nil {
		h.writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"account_id": b.AccountID,
		"status":     b.Status,
		"tier":       b.Tier,
	})
}

func (h *Handler) withServiceAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if h.serviceToken == "" {
			writeJSON(w, http.StatusServiceUnavailable, map[string]any{
				"error": "verification_service_unconfigured",
			})
			return
		}
		if !matchBearer(r.Header.Get("Authorization"), h.serviceToken) {
			writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
			return
		}
		next(w, r)
	}
}

func (h *Handler) withAdminAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if h.adminToken == "" || !matchBearer(r.Header.Get("Authorization"), h.adminToken) {
			writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
			return
		}
		next(w, r)
	}
}

func matchBearer(header, expected string) bool {
	if !strings.HasPrefix(header, "Bearer ") {
		return false
	}
	got := strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
	return subtle.ConstantTimeCompare([]byte(got), []byte(expected)) == 1
}

func (h *Handler) writeError(w http.ResponseWriter, err error) {
	var cooldownErr *CooldownError
	if errors.As(err, &cooldownErr) {
		writeJSON(w, http.StatusTooManyRequests, map[string]any{
			"error":          "transfer_cooldown_active",
			"cooldown_until": cooldownErr.CooldownUntil,
		})
		return
	}

	switch {
	case errors.Is(err, ErrInvalidInput), errors.Is(err, ErrInvalidPhoneNumber),
		errors.Is(err, ErrUnsupportedOAuthProvider), errors.Is(err, ErrOAuthTransferUnsupported):
		writeJSON(w, http.StatusUnprocessableEntity, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrVoIPCarrierBlocked), errors.Is(err, ErrBindingSuspended),
		errors.Is(err, ErrOAuthEmailNotVerified), errors.Is(err, ErrOAuthAccountTooNew):
		writeJSON(w, http.StatusForbidden, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrDuplicateBinding):
		writeJSON(w, http.StatusConflict, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrSMSChallengeInvalid), errors.Is(err, ErrSMSChallengeExpired),
		errors.Is(err, ErrSMSCodeMismatch), errors.Is(err, ErrPassportProofInvalid),
		errors.Is(err, ErrPassportChallengeInvalid),
		errors.Is(err, ErrOAuthStateInvalid), errors.Is(err, ErrOAuthStateExpired),
		errors.Is(err, ErrOAuthExchangeFailed):
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrSMSTooManyAttempts):
		writeJSON(w, http.StatusTooManyRequests, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrNotFound):
		writeJSON(w, http.StatusNotFound, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrStatusSyncUnavailable), errors.Is(err, ErrPassportVerifierUnavailable), errors.Is(err, ErrSMSProviderFailed),
		errors.Is(err, ErrOAuthProviderUnconfigured), errors.Is(err, ErrSMSUnavailable):
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": err.Error()})
	default:
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "verification_internal_error"})
	}
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}
