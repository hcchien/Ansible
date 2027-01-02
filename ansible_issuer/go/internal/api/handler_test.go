package api_test

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/trisaura/ansible_issuer/internal/api"
	"github.com/trisaura/ansible_issuer/internal/vc"
)

type fixture struct {
	*api.Handler
	issuer *vc.Issuer
}

func newTestHandler(t *testing.T) *fixture {
	t.Helper()
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	iss, err := vc.NewIssuer(vc.Config{
		IssuerDID:  "did:web:issuer.elix.cool",
		IssuerURL:  "https://issuer.elix.cool",
		PrivKeyHex: hex.EncodeToString(priv.Seed()),
		TTLDays:    90,
	}, vc.NewStore())
	if err != nil {
		t.Fatal(err)
	}
	return &fixture{api.NewLifecycleHandler(iss), iss}
}

func call(h *fixture, method, path string, body any) *httptest.ResponseRecorder {
	var buf bytes.Buffer
	if body != nil {
		_ = json.NewEncoder(&buf).Encode(body)
	}
	r := httptest.NewRequest(method, path, &buf)
	r.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	mux := http.NewServeMux()
	h.RegisterLifecycle(mux)
	mux.ServeHTTP(w, r)
	return w
}

func bodyJSON(t *testing.T, w *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var out map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
		t.Fatalf("decode body: %v\nbody: %s", err, w.Body)
	}
	return out
}

func TestCloudRunProbeAliases(t *testing.T) {
	h := newTestHandler(t)
	for _, path := range []string{"/health", "/ready"} {
		legacy := call(h, http.MethodGet, path+"z", nil)
		alias := call(h, http.MethodGet, path, nil)
		if alias.Code != legacy.Code || alias.Code == 404 || alias.Body.String() != legacy.Body.String() {
			t.Fatalf("probe mismatch for %s", path)
		}
	}
}

func TestHealthzReturnsOK(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodGet, "/healthz", nil)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body)
	}
	if bodyJSON(t, w)["status"] != "ok" {
		t.Fatalf("unexpected body: %v", bodyJSON(t, w))
	}
}
