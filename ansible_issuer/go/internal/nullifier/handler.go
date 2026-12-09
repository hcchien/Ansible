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
	engine       *Engine
	sms          *SMSService
	passport     *PassportService
	serviceToken string
	adminToken   string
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

func (h *Handler) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v3/verify/sms/start", h.withServiceAuth(h.handleSMSStart))
	mux.HandleFunc("POST /api/v3/verify/sms/complete", h.withServiceAuth(h.handleSMSComplete))
	mux.HandleFunc("POST /api/v3/verify/passport/complete", h.withServiceAuth(h.handlePassportComplete))
	mux.HandleFunc("POST /api/v3/verify/nullifiers/revoke", h.withAdminAuth(h.handleRevoke))
}

func (h *Handler) handleSMSStart(w http.ResponseWriter, r *http.Request) {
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

func (h *Handler) handleRevoke(w http.ResponseWriter, r *http.Request) {
	var req struct {
		NullifierHash string `json:"nullifier_hash"`
		Action        string `json:"action"` // "revoke" or "suspend"
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid_json"})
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
	case errors.Is(err, ErrInvalidInput), errors.Is(err, ErrInvalidPhoneNumber):
		writeJSON(w, http.StatusUnprocessableEntity, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrVoIPCarrierBlocked), errors.Is(err, ErrBindingSuspended):
		writeJSON(w, http.StatusForbidden, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrDuplicateBinding):
		writeJSON(w, http.StatusConflict, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrSMSChallengeInvalid), errors.Is(err, ErrSMSChallengeExpired),
		errors.Is(err, ErrSMSCodeMismatch), errors.Is(err, ErrPassportProofInvalid):
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrSMSTooManyAttempts):
		writeJSON(w, http.StatusTooManyRequests, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrNotFound):
		writeJSON(w, http.StatusNotFound, map[string]any{"error": err.Error()})
	case errors.Is(err, ErrPassportVerifierUnavailable), errors.Is(err, ErrSMSProviderFailed):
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
