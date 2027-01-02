// Package api maintains status and revocation for credentials issued before
// Elix switched to independent issuers. There is no enrollment API.
package api

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strings"

	"github.com/trisaura/ansible_issuer/internal/metrics"
	"github.com/trisaura/ansible_issuer/internal/vc"
)

type Handler struct {
	issuer     *vc.Issuer
	metrics    *metrics.Registry
	adminToken string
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

// NewLifecycleHandler retains public keys, status and guarded revocation for
// existing holders. No provider, OTP issuer or document reader is initialized.
func NewLifecycleHandler(issuer *vc.Issuer) *Handler {
	return &Handler{issuer: issuer, metrics: metrics.NewRegistry()}
}

func (h *Handler) RegisterLifecycle(mux *http.ServeMux) {
	for _, path := range []string{"GET /health", "GET /healthz"} {
		mux.HandleFunc(path, h.healthz)
	}
	for _, path := range []string{"GET /ready", "GET /readyz"} {
		mux.HandleFunc(path, func(w http.ResponseWriter, r *http.Request) {
			writeJSON(w, http.StatusOK, map[string]string{"status": "ready", "issuance": "retired"})
		})
	}
	mux.Handle("GET /metrics", h.metrics.Handler())
	mux.HandleFunc("GET /.well-known/did.json", h.didDocument)
	mux.HandleFunc("GET /api/v1/vc/status/{id}", h.instrument("vc_status", h.status))
	mux.HandleFunc("POST /api/v1/internal/vc/revoke/{id}", h.instrument("vc_revoke", h.revoke))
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

func (h *Handler) healthz(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"status": "ok"})
}

// didDocument serves the issuer's did:web DID document so external W3C verifiers
// can resolve the assertion key used in issued credential proofs.
func (h *Handler) didDocument(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, h.issuer.DIDDocument())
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

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]any{"error": code})
}
