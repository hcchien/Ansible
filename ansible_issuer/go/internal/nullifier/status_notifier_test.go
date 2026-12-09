package nullifier

import (
	"bytes"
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

func TestRevokeSynchronizesCoreBeforeSuccessAndCanRetry(t *testing.T) {
	engine := NewEngine(commitment.NewSet("test-pepper", nil), NewMemoryStore())
	bound, err := engine.BindRaw(context.Background(), SourcePassportNFC, 2, "private-doc", "did:elix:holder", false)
	if err != nil {
		t.Fatal(err)
	}
	handler := NewHandler(engine, nil, nil, "service", "admin")
	mux := http.NewServeMux()
	handler.Register(mux)
	revoke := func(action string) *httptest.ResponseRecorder {
		body, _ := json.Marshal(map[string]string{"nullifier_hash": bound.Binding.NullifierHash, "action": action})
		r := httptest.NewRequest(http.MethodPost, "/api/v3/verify/nullifiers/revoke", bytes.NewReader(body))
		r.Header.Set("Authorization", "Bearer admin")
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, r)
		return w
	}
	if w := revoke("revoke"); w.Code != 503 {
		t.Fatalf("unconfigured callback: %d", w.Code)
	}
	current, _ := engine.store.FindByAnyHash(context.Background(), []string{bound.Binding.NullifierHash})
	if current.Status != StatusActive {
		t.Fatal("must not acknowledge unsynchronized invalidation")
	}
	handler.WithStatusNotifier(func(context.Context, Binding, Status) error { return errors.New("offline") })
	if w := revoke("suspend"); w.Code != 503 {
		t.Fatalf("failed callback: %d", w.Code)
	}
	called := 0
	handler.WithStatusNotifier(func(_ context.Context, b Binding, status Status) error {
		called++
		if b.AccountID != "did:elix:holder" || status != StatusSuspended {
			t.Fatal("wrong invalidation")
		}
		return nil
	})
	for i := 0; i < 2; i++ {
		if w := revoke("suspend"); w.Code != 200 {
			t.Fatalf("retry: %d %s", w.Code, w.Body)
		}
	}
	if called != 2 {
		t.Fatal("expected retry delivery")
	}
	current, _ = engine.store.FindByAnyHash(context.Background(), []string{bound.Binding.NullifierHash})
	if current.Status != StatusSuspended {
		t.Fatal("suspension not persisted")
	}
	if w := revoke("activate"); w.Code != 422 {
		t.Fatalf("invalid action: %d", w.Code)
	}
}

func TestStatusNotifierSendsOnlyMinimalInvalidationAndRequiresAcknowledgement(t *testing.T) {
	secret := strings.Repeat("s", 40)
	ack := true
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+secret || r.URL.Path != "/api/v3/internal/verification/status" {
			t.Error("wrong authentication/path")
		}
		var payload map[string]string
		if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
			t.Fatal(err)
		}
		if len(payload) != 3 || payload["account_id"] != "did:elix:holder" ||
			payload["source"] != "passport_nfc" || payload["status"] != "revoked" {
			t.Errorf("unexpected payload: %v", payload)
		}
		json.NewEncoder(w).Encode(map[string]bool{"accepted": ack})
	}))
	defer server.Close()
	notify := NewHTTPStatusNotifier(server.URL, secret)
	binding := Binding{AccountID: "did:elix:holder", Source: SourcePassportNFC, NullifierHash: "must-not-leave-issuer"}
	if err := notify(context.Background(), binding, StatusRevoked); err != nil {
		t.Fatal(err)
	}
	ack = false
	if !errors.Is(notify(context.Background(), binding, StatusRevoked), ErrStatusSyncUnavailable) {
		t.Fatal("false acknowledgement accepted")
	}
	if !errors.Is(NewHTTPStatusNotifier(server.URL, "")(context.Background(), binding, StatusRevoked), ErrStatusSyncUnavailable) {
		t.Fatal("missing secret accepted")
	}
}

func TestQualificationExpiriesAreDerivedPerClaim(t *testing.T) {
	credentials := []map[string]any{
		{"type": []any{"VerifiableCredential", "TrisAuraHumanityCredential"}, "validUntil": "2027-12-09T00:00:00Z"},
		{"type": []any{"VerifiableCredential", "NationalityCredential"}, "validUntil": "2027-01-09T00:00:00Z"},
		{"type": []any{"VerifiableCredential", "AgeOver18Credential"}, "validUntil": "2027-06-09T00:00:00Z"},
	}
	human, attrs := qualificationExpiries(credentials)
	if human == nil || human.Format(time.RFC3339) != "2027-12-09T00:00:00Z" ||
		attrs[AttrTWNCitizen] != "2027-01-09T00:00:00Z" || attrs[AttrAge18Plus] != "2027-06-09T00:00:00Z" {
		t.Fatalf("unexpected validity: %v %v", human, attrs)
	}
}
