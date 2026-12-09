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

type fakeSMSSender struct {
	sentCode string
}

func (f *fakeSMSSender) SendOTP(_ context.Context, _ string, code string) error {
	f.sentCode = code
	return nil
}

type fakePassportVerifier struct {
	scopedID string
	valid    bool
}

func (f *fakePassportVerifier) VerifyProof(_ context.Context, _ string, _ map[string]any) (PassportProofResult, error) {
	return PassportProofResult{
		Valid:            f.valid,
		ScopedIdentifier: f.scopedID,
		Jurisdiction:     "TW",
	}, nil
}

func TestDomainSeparationAndPepperRotation(t *testing.T) {
	hSMS := ComputeDomainNullifier("pepper-1", SourceSMSOTP, "shared-id")
	hPass := ComputeDomainNullifier("pepper-1", SourcePassportNFC, "shared-id")
	if hSMS == hPass {
		t.Fatalf("expected domain-separated hashes for sms vs passport, got identical %s", hSMS)
	}

	store := NewMemoryStore()
	engOld := NewEngine(commitment.NewSet("pepper-old", nil), store)
	if _, err := engOld.BindRaw(context.Background(), SourcePassportNFC, TierLv2Document, "doc-001", "did:elix:zacc1", false); err != nil {
		t.Fatalf("initial bind failed: %v", err)
	}

	// Rotate pepper while retaining previous pepper — duplicate must still be detected!
	engRotated := NewEngine(commitment.NewSet("pepper-new", []string{"pepper-old"}), store)
	_, err := engRotated.BindRaw(context.Background(), SourcePassportNFC, TierLv2Document, "doc-001", "did:elix:zacc2", false)
	if !errors.Is(err, ErrDuplicateBinding) {
		t.Fatalf("expected ErrDuplicateBinding after pepper rotation, got %v", err)
	}
}

func TestLv2TransferCooldownAndAtomicDowngrade(t *testing.T) {
	now := time.Date(2026, 12, 9, 12, 0, 0, 0, time.UTC)
	store := NewMemoryStore()
	eng := NewEngine(commitment.NewSet("pepper-secret-32-bytes-minimum!!", nil), store).WithClock(func() time.Time { return now })

	// Bind doc to account 1
	res1, err := eng.BindRaw(context.Background(), SourcePassportNFC, TierLv2Document, "passport-unique-1", "did:elix:zacc1", false)
	if err != nil {
		t.Fatalf("bind 1 failed: %v", err)
	}
	if res1.Transferred || res1.DowngradedAccountID != "" {
		t.Fatalf("expected fresh bind, got %+v", res1)
	}

	// Transfer attempt after 30 days (< 90-day cooldown) must be rejected with CooldownError
	now = now.Add(30 * 24 * time.Hour)
	_, err = eng.BindRaw(context.Background(), SourcePassportNFC, TierLv2Document, "passport-unique-1", "did:elix:zacc2", true)
	var coolErr *CooldownError
	if !errors.As(err, &coolErr) {
		t.Fatalf("expected CooldownError during 90d window, got %v", err)
	}

	// Transfer attempt after 91 days succeeds and returns DowngradedAccountID = did:elix:zacc1
	now = now.Add(61 * 24 * time.Hour)
	res2, err := eng.BindRaw(context.Background(), SourcePassportNFC, TierLv2Document, "passport-unique-1", "did:elix:zacc2", true)
	if err != nil {
		t.Fatalf("post-cooldown transfer failed: %v", err)
	}
	if !res2.Transferred || res2.DowngradedAccountID != "did:elix:zacc1" || res2.Binding.AccountID != "did:elix:zacc2" {
		t.Fatalf("unexpected transfer result: %+v", res2)
	}

	// Suspended binding blocks all re-binding
	if _, err := eng.Suspend(context.Background(), res2.Binding.NullifierHash); err != nil {
		t.Fatalf("suspend failed: %v", err)
	}
	now = now.Add(100 * 24 * time.Hour)
	_, err = eng.BindRaw(context.Background(), SourcePassportNFC, TierLv2Document, "passport-unique-1", "did:elix:zacc3", true)
	if !errors.Is(err, ErrBindingSuspended) {
		t.Fatalf("expected ErrBindingSuspended, got %v", err)
	}
}

func TestSMSFlowVoIPBlockingAndZeroRawPII(t *testing.T) {
	store := NewMemoryStore()
	eng := NewEngine(commitment.NewSet("pepper-secret-32-bytes-minimum!!", nil), store)
	sender := &fakeSMSSender{}
	sms := NewSMSService(eng, DefaultCarrierPolicy{BlockedPrefixes: []string{"+1555"}}, sender, false)

	// VoIP number (+88670...) blocked immediately
	if _, err := sms.Start(context.Background(), "did:elix:za1", "+886701234567"); !errors.Is(err, ErrVoIPCarrierBlocked) {
		t.Fatalf("expected ErrVoIPCarrierBlocked, got %v", err)
	}

	// Local Taiwan mobile number (0912-345-678 -> +886912345678) succeeds
	startRes, err := sms.Start(context.Background(), "did:elix:za1", "0912-345-678")
	if err != nil {
		t.Fatalf("sms start failed: %v", err)
	}
	if sender.sentCode == "" || len(sender.sentCode) != 6 {
		t.Fatalf("expected 6-digit OTP sent, got %q", sender.sentCode)
	}

	// Wrong code rejected
	if _, err := sms.Complete(context.Background(), startRes.ChallengeID, "did:elix:za1", "000000", false); !errors.Is(err, ErrSMSCodeMismatch) {
		t.Fatalf("expected ErrSMSCodeMismatch, got %v", err)
	}

	// Correct code binds Lv.1 nullifier
	bindRes, err := sms.Complete(context.Background(), startRes.ChallengeID, "did:elix:za1", sender.sentCode, false)
	if err != nil {
		t.Fatalf("sms complete failed: %v", err)
	}
	if bindRes.Binding.Tier != TierLv1SMS || bindRes.Binding.Source != SourceSMSOTP {
		t.Fatalf("unexpected Lv.1 binding: %+v", bindRes.Binding)
	}
	// Ensure raw phone is NEVER present in the persisted hash
	if strings.Contains(bindRes.Binding.NullifierHash, "0912345678") || strings.Contains(bindRes.Binding.NullifierHash, "886912345678") {
		t.Fatalf("raw phone number leaked into nullifier hash!")
	}
}

func TestHTTPHandlerNeverExposesNullifierHash(t *testing.T) {
	store := NewMemoryStore()
	eng := NewEngine(commitment.NewSet("pepper-secret-32-bytes-minimum!!", nil), store)
	sms := NewSMSService(eng, DefaultCarrierPolicy{}, &fakeSMSSender{}, true)
	pass := NewPassportService(eng, &fakePassportVerifier{valid: true, scopedID: "zk-scoped-123"})
	handler := NewHandler(eng, sms, pass, "internal-svc-token", "admin-token")

	mux := http.NewServeMux()
	handler.Register(mux)

	// Unauthenticated call rejected with 401
	unauthReq := httptest.NewRequest(http.MethodPost, "/api/v3/verify/passport/complete", bytes.NewBufferString(`{}`))
	unauthRec := httptest.NewRecorder()
	mux.ServeHTTP(unauthRec, unauthReq)
	if unauthRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 without service token, got %d", unauthRec.Code)
	}

	// Authenticated Passport Lv.2 verification succeeds and never returns nullifier_hash
	payload := `{"account_id":"did:elix:zpass1","proof_envelope":{"proof":"zk-ok"}}`
	req := httptest.NewRequest(http.MethodPost, "/api/v3/verify/passport/complete", bytes.NewBufferString(payload))
	req.Header.Set("Authorization", "Bearer internal-svc-token")
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", rec.Code, rec.Body.String())
	}
	var resp map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if resp["verified"] != true || resp["trust_tier"] != float64(2) {
		t.Fatalf("unexpected response: %+v", resp)
	}
	if _, leaked := resp["nullifier_hash"]; leaked {
		t.Fatalf("nullifier_hash must never be returned outside the Verification Service boundary")
	}
}
