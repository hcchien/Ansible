package nullifier

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/trisaura/ansible_issuer/internal/commitment"
)

func smsTestMux(sms *SMSService, eng *Engine) *http.ServeMux {
	mux := http.NewServeMux()
	NewHandler(eng, sms, nil, "internal-svc-token", "admin-token").Register(mux)
	return mux
}

func smsTestPost(mux *http.ServeMux, path, body, token string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(body))
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	return rec
}

func assertSMSUnavailable(t *testing.T, rec *httptest.ResponseRecorder) {
	t.Helper()
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503, got %d: %s", rec.Code, rec.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if len(body) != 1 || body["error"] != "sms_unavailable" {
		t.Fatalf("unexpected body: %s", rec.Body.String())
	}
}

func TestSMSWithoutSenderIsUnavailable(t *testing.T) {
	store := NewMemoryStore()
	eng := NewEngine(commitment.NewSet("pepper-secret-32-bytes-minimum!!", nil), store)
	sms := NewSMSService(eng, nil, nil, false)
	mux := smsTestMux(sms, eng)
	ctx := context.Background()

	for _, tc := range []struct{ path, body string }{
		{"/api/v3/verify/sms/start", `{"account_id":"did:elix:za1","phone":"+886912345678"}`},
		{"/api/v3/verify/sms/start", `{"account_id":"did:elix:za1","phone":"invalid"}`},
		{"/api/v3/verify/sms/start", `{}`},
		{"/api/v3/verify/sms/complete", `{"challenge_id":"sms_missing","account_id":"did:elix:za1","code":"123456"}`},
	} {
		assertSMSUnavailable(t, smsTestPost(mux, tc.path, tc.body, "internal-svc-token"))
		if rec := smsTestPost(mux, tc.path, tc.body, ""); rec.Code != http.StatusUnauthorized {
			t.Fatalf("unauthenticated %s: expected 401, got %d", tc.path, rec.Code)
		}
	}

	if res, err := sms.Start(ctx, "did:elix:za1", "+886912345678"); !errors.Is(err, ErrSMSUnavailable) || res.ChallengeID != "" {
		t.Fatalf("expected unavailable start, got %+v, %v", res, err)
	}
	if len(sms.challenges) != 0 {
		t.Fatalf("expected no challenge, got %d", len(sms.challenges))
	}

	// Even a pre-existing challenge with the correct code must not complete.
	sms.challenges["sms_existing"] = &smsChallenge{
		challengeID:     "sms_existing",
		accountID:       "did:elix:za1",
		nullifierHashes: eng.ComputeAllNullifiers(SourceSMSOTP, "+886912345678"),
		code:            "123456",
		expiresAt:       time.Now().UTC().Add(time.Minute),
	}
	assertSMSUnavailable(t, smsTestPost(mux, "/api/v3/verify/sms/complete",
		`{"challenge_id":"sms_existing","account_id":"did:elix:za1","code":"123456"}`, "internal-svc-token"))
	if _, err := sms.Complete(ctx, "sms_existing", "did:elix:za1", "123456", false); !errors.Is(err, ErrSMSUnavailable) {
		t.Fatalf("expected ErrSMSUnavailable, got %v", err)
	}
	if len(store.bindings) != 0 {
		t.Fatalf("expected no binding, got %d", len(store.bindings))
	}
}

func TestSMSMockModeKeepsDevelopmentFlow(t *testing.T) {
	eng := NewEngine(commitment.NewSet("pepper-secret-32-bytes-minimum!!", nil), NewMemoryStore())
	sms := NewSMSService(eng, nil, nil, true)
	mux := smsTestMux(sms, eng)

	rec := smsTestPost(mux, "/api/v3/verify/sms/start", `{"account_id":"did:elix:za1","phone":"+886912345678"}`, "internal-svc-token")
	if rec.Code != http.StatusCreated {
		t.Fatalf("expected 201, got %d: %s", rec.Code, rec.Body.String())
	}
	var start SMSStartResult
	if err := json.Unmarshal(rec.Body.Bytes(), &start); err != nil {
		t.Fatal(err)
	}
	if start.ChallengeID == "" || len(start.DebugCode) != 6 {
		t.Fatalf("expected mock challenge with debug code, got %+v", start)
	}
	body, _ := json.Marshal(map[string]string{
		"challenge_id": start.ChallengeID,
		"account_id":   "did:elix:za1",
		"code":         start.DebugCode,
	})
	done := smsTestPost(mux, "/api/v3/verify/sms/complete", string(body), "internal-svc-token")
	if done.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", done.Code, done.Body.String())
	}
}
