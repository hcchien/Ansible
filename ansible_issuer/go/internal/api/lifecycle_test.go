package api_test

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/trisaura/ansible_issuer/internal/api"
	"github.com/trisaura/ansible_issuer/internal/oid4vci"
)

func TestElixLifecycleRoutes(t *testing.T) {
	mux := http.NewServeMux()
	api.NewLifecycleHandler(nil).RegisterLifecycle(mux)
	new(oid4vci.Handler).RegisterLifecycle(mux)
	for _, path := range []string{
		"/api/v1/vc/request", "/api/v1/vc/issue", "/api/v1/vc/tw/start", "/api/v1/vc/tw/callback", "/api/v1/vc/tw/issue",
		"/api/v1/vc/mobilemoica/start", "/api/v1/vc/mobilemoica/issue", "/api/v1/vc/passport/challenges", "/api/v1/vc/passport/issue",
		"/api/v1/vc/derived/challenges", "/api/v1/vc/derived/evidence", "/api/v1/vc/desktop-certificate/attestations",
		"/api/v1/vc/natural-person-card/challenges", "/api/v1/vc/natural-person-card/issue",
		"/tenants/example/credential", "/tenants/example/issuance-requests", "/api/v1/hosted-issuers/example/credential-offers",
	} {
		r := httptest.NewRequest("POST", path, strings.NewReader("invalid"))
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, r)
		if w.Code != 404 {
			t.Errorf("retired route %s returned %d", path, w.Code)
		}
	}
	for methodPath, code := range map[string]int{"GET /ready": 200, "GET /health": 200, "POST /api/v1/internal/vc/revoke/example": 503} {
		method, path, _ := strings.Cut(methodPath, " ")
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, httptest.NewRequest(method, path, nil))
		if w.Code != code {
			t.Errorf("%s: %d", methodPath, w.Code)
		}
	}
}
