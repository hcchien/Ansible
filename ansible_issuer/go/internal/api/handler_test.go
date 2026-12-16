package api_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/trisaura/ansible_issuer/internal/api"
	"github.com/trisaura/ansible_issuer/internal/commitment"
	"github.com/trisaura/ansible_issuer/internal/otp"
	"github.com/trisaura/ansible_issuer/internal/provider"
	"github.com/trisaura/ansible_issuer/internal/vc"
)

const (
	testDID    = "did:plc:abcdefghijklmnop"
	testEmail  = "alice@example.com"
	testPepper = "test-pepper"
)

type fakePassportVerifier struct {
	err error
}

type fakeDerivedEnvelopeVerifier struct {
	want []byte
	err  error
}

func (v fakeDerivedEnvelopeVerifier) VerifyMyDataEnvelope(_ context.Context, evidence []byte, _ string, _ time.Time) (api.MyDataEnvelopeResult, error) {
	if v.err != nil {
		return api.MyDataEnvelopeResult{}, v.err
	}
	if v.want != nil && !bytes.Equal(evidence, v.want) {
		return api.MyDataEnvelopeResult{}, errors.New("unexpected evidence")
	}
	return api.MyDataEnvelopeResult{CertificateSHA256: strings.Repeat("b", 64), DataFileCount: 1}, nil
}

type fakeDerivedDIDControl struct{ err error }

func (v fakeDerivedDIDControl) VerifyDIDSignature(_ string, payload []byte, signature string) error {
	if v.err != nil || len(payload) == 0 || signature != "holder-signature" {
		return errors.New("invalid signature")
	}
	return nil
}

func configureDerivedCredential(h *api.Handler, store api.DerivedChallengeStore, evidence []byte) {
	h.ConfigureDerivedCredential(api.DerivedCredentialConfig{
		Challenges:         store,
		IssuerURL:          "https://issuer.elix.cool",
		EnvelopeVerifier:   fakeDerivedEnvelopeVerifier{want: evidence},
		DIDControlVerifier: fakeDerivedDIDControl{},
	})
}

func (v fakePassportVerifier) VerifyPassportBinding(
	proof api.PassportBindingProof,
) (api.PassportBindingResult, error) {
	if v.err != nil {
		return api.PassportBindingResult{}, v.err
	}
	return api.PassportBindingResult{
		PersonhoodBindingInput: testTWPersonBindingInput("Z123000000"),
		PassportNumberHash:     proof.PassportNumberHash,
		Nationality:            proof.Nationality,
		AgeOver18:              true,
		VerifiedAt:             time.Date(2026, 5, 24, 0, 0, 0, 0, time.UTC),
	}, nil
}

func testTWPersonBindingInput(nationalID string) string {
	digest := sha256.Sum256([]byte("tris-aura:person-binding:tw:v1" + nationalID))
	return "0x00" + hex.EncodeToString(digest[:31])
}

func configurePassportVerifier(h *api.Handler) {
	h.ConfigurePassport(api.PassportConfig{Verifier: fakePassportVerifier{}})
}

func configurePassportChallengeVerifier(h *api.Handler) {
	h.ConfigurePassport(api.PassportConfig{
		Verifier:   fakePassportVerifier{},
		Challenges: api.NewMemoryPassportChallengeStore(),
		IssuerURL:  "https://issuer.elix.cool",
	})
}

func newTestHandler(t *testing.T) *api.Handler {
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
	return api.NewHandler(
		otp.NewStore(5*time.Minute),
		provider.Mock{},
		iss,
		commitment.NewSet(testPepper, nil),
		true,
	)
}

func call(h *api.Handler, method, path string, body any) *httptest.ResponseRecorder {
	var buf bytes.Buffer
	if body != nil {
		_ = json.NewEncoder(&buf).Encode(body)
	}
	r := httptest.NewRequest(method, path, &buf)
	r.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	mux := http.NewServeMux()
	h.Register(mux)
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

func getOTP(t *testing.T, h *api.Handler) string {
	t.Helper()
	w := call(h, http.MethodPost, "/api/v1/vc/request", map[string]any{
		"did": testDID, "email": testEmail,
	})
	if w.Code != http.StatusOK {
		t.Fatalf("request failed: %d %s", w.Code, w.Body)
	}
	code, ok := bodyJSON(t, w)["otp"].(string)
	if !ok {
		t.Fatal("no otp in request response")
	}
	return code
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

func TestDerivedChallengeBindsOneMinimalMyDataRequest(t *testing.T) {
	h := newTestHandler(t)
	store := api.NewMemoryDerivedChallengeStore()
	configureDerivedCredential(h, store, nil)
	sourceDigest := strings.Repeat("a", 64)
	w := call(h, http.MethodPost, "/api/v1/vc/derived/challenges", map[string]any{
		"holder_did": testDID, "source_kind": "mydata-household",
		"source_digest": sourceDigest, "requested_claim": "ageOver18",
		"purpose": "prove_age_over_18", "consent_version": "mydata-derived-v1",
	})
	if w.Code != http.StatusCreated {
		t.Fatalf("expected 201, got %d: %s", w.Code, w.Body)
	}
	body := bodyJSON(t, w)
	if body["requested_claim"] != "ageOver18" || body["source_kind"] != "mydata-household" || body["audience"] != "https://issuer.elix.cool" {
		t.Fatalf("unexpected challenge binding: %#v", body)
	}
	if _, exists := body["claim_value"]; exists {
		t.Fatal("challenge must not contain an app-produced claim value")
	}
	challenge, err := store.GetDerivedChallenge(body["challenge_id"].(string), time.Now())
	if err != nil {
		t.Fatal(err)
	}
	if challenge.BindingHash == sourceDigest || challenge.NonceHash == body["nonce"] {
		t.Fatal("store must retain only hashes of the source binding and nonce")
	}
	nonceHash := sha256.Sum256([]byte(body["nonce"].(string)))
	if err := store.ConsumeDerivedChallenge(challenge.ID, testDID, hex.EncodeToString(nonceHash[:]), challenge.BindingHash, time.Now()); err != nil {
		t.Fatal(err)
	}
	if err := store.ConsumeDerivedChallenge(challenge.ID, testDID, hex.EncodeToString(nonceHash[:]), challenge.BindingHash, time.Now()); !errors.Is(err, api.ErrInvalidDerivedChallenge) {
		t.Fatalf("expected replay rejection, got %v", err)
	}
}

func TestDerivedChallengeRejectsUnsupportedOrBroadenedRequest(t *testing.T) {
	h := newTestHandler(t)
	configureDerivedCredential(h, api.NewMemoryDerivedChallengeStore(), nil)
	for _, body := range []map[string]any{
		{
			"holder_did": testDID, "source_kind": "mydata-income",
			"source_digest": strings.Repeat("a", 64), "requested_claim": "ageOver18",
			"purpose": "prove_age_over_18", "consent_version": "mydata-derived-v1",
		},
		{
			"holder_did": testDID, "source_kind": "mydata-household",
			"source_digest": strings.Repeat("a", 64), "requested_claim": "ageOver18",
			"purpose": "prove_humanity", "consent_version": "mydata-derived-v1",
		},
		{
			"holder_did": testDID, "source_kind": "mydata-household",
			"source_digest": "not-a-digest", "requested_claim": "ageOver18",
			"purpose": "prove_age_over_18", "consent_version": "mydata-derived-v1",
		},
		{
			"holder_did": testDID, "source_kind": "mydata-household",
			"source_digest": strings.Repeat("a", 64), "requested_claim": "ageOver18",
			"purpose": "prove_age_over_18", "consent_version": "mydata-derived-v1",
			"national_id": "A123456789",
		},
	} {
		w := call(h, http.MethodPost, "/api/v1/vc/derived/challenges", body)
		if w.Code != http.StatusBadRequest {
			t.Fatalf("expected 400, got %d: %s", w.Code, w.Body)
		}
	}
}

func TestDerivedEvidenceUsesOneHolderSignedBoundedSession(t *testing.T) {
	evidence := []byte("official-envelope-bytes")
	digest := sha256.Sum256(evidence)
	sourceDigest := hex.EncodeToString(digest[:])
	h := newTestHandler(t)
	store := api.NewMemoryDerivedChallengeStore()
	configureDerivedCredential(h, store, evidence)
	challengeResponse := call(h, http.MethodPost, "/api/v1/vc/derived/challenges", map[string]any{
		"holder_did": testDID, "source_kind": "mydata-household",
		"source_digest": sourceDigest, "requested_claim": "ageOver18",
		"purpose": "prove_age_over_18", "consent_version": "mydata-derived-v1",
	})
	if challengeResponse.Code != http.StatusCreated {
		t.Fatalf("challenge: %d %s", challengeResponse.Code, challengeResponse.Body)
	}
	challenge := bodyJSON(t, challengeResponse)

	request := httptest.NewRequest(http.MethodPost, "/api/v1/vc/derived/evidence", bytes.NewReader(evidence))
	request.Header.Set("Content-Type", "application/vnd.elix.mydata-evidence+zip")
	request.Header.Set("X-Elix-Challenge-ID", challenge["challenge_id"].(string))
	request.Header.Set("X-Elix-Challenge-Nonce", challenge["nonce"].(string))
	request.Header.Set("X-Elix-Holder-DID", testDID)
	request.Header.Set("X-Elix-Audience", "https://issuer.elix.cool")
	request.Header.Set("X-Elix-Source-Kind", "mydata-household")
	request.Header.Set("X-Elix-Source-Digest", sourceDigest)
	request.Header.Set("X-Elix-Requested-Claim", "ageOver18")
	request.Header.Set("X-Elix-Purpose", "prove_age_over_18")
	request.Header.Set("X-Elix-Consent-Version", "mydata-derived-v1")
	request.Header.Set("X-Elix-Holder-Signature", "holder-signature")
	mux := http.NewServeMux()
	h.Register(mux)
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("evidence: %d %s", response.Code, response.Body)
	}
	body := bodyJSON(t, response)
	if body["status"] != "verified" || body["source_digest"] != sourceDigest || body["certificate_sha256"] != strings.Repeat("b", 64) {
		t.Fatalf("unexpected receipt: %#v", body)
	}
	if _, exists := body["evidence"]; exists {
		t.Fatal("receipt must not echo raw evidence")
	}

	replay := httptest.NewRecorder()
	replayRequest := request.Clone(context.Background())
	replayRequest.Body = io.NopCloser(bytes.NewReader(evidence))
	mux.ServeHTTP(replay, replayRequest)
	if replay.Code != http.StatusUnauthorized {
		t.Fatalf("expected replay rejection, got %d: %s", replay.Code, replay.Body)
	}
}

func TestReadyzReportsUnconfiguredTWProvider(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodGet, "/readyz", nil)
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503, got %d: %s", w.Code, w.Body)
	}
	body := bodyJSON(t, w)
	if body["tw_provider"] != "unconfigured" {
		t.Fatalf("unexpected body: %v", body)
	}
}

func TestReadyzReportsConfiguredTWProvider(t *testing.T) {
	h := newTestHandler(t)
	h.ConfigureTWProvider(api.TWProviderConfig{
		SessionStore: provider.NewMemorySessionStore(time.Now),
		Verifier: provider.NewContractProofVerifier(provider.ContractProofConfig{
			SharedSecret: "provider-secret",
			Audience:     "trisaura-issuer",
			Now:          time.Now,
		}),
		BaseAuthURL: "https://provider.example/authorize",
		TTL:         5 * time.Minute,
	})

	w := call(h, http.MethodGet, "/readyz", nil)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body)
	}
	body := bodyJSON(t, w)
	if body["tw_provider"] != "configured" {
		t.Fatalf("unexpected body: %v", body)
	}
	if body["authorization_url"] != nil || body["session_store_path"] != nil {
		t.Fatalf("readiness leaked config details: %v", body)
	}
}

func TestRequest_MockModeReturnsOTP(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodPost, "/api/v1/vc/request", map[string]any{
		"did": testDID, "email": testEmail,
	})
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body)
	}
	code, ok := bodyJSON(t, w)["otp"].(string)
	if !ok || len(code) != 6 {
		t.Fatalf("expected 6-digit OTP, got %v", bodyJSON(t, w))
	}
}

func TestRequest_MissingEmail(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodPost, "/api/v1/vc/request", map[string]any{"did": testDID})
	if w.Code != http.StatusUnprocessableEntity {
		t.Fatalf("expected 422, got %d", w.Code)
	}
}

func TestRequest_InvalidEmail(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodPost, "/api/v1/vc/request", map[string]any{
		"did": testDID, "email": "not-an-email",
	})
	if w.Code != http.StatusUnprocessableEntity {
		t.Fatalf("expected 422, got %d", w.Code)
	}
	if bodyJSON(t, w)["error"] != "invalid_email" {
		t.Fatalf("unexpected error: %v", bodyJSON(t, w))
	}
}

func TestRequest_InvalidDID(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodPost, "/api/v1/vc/request", map[string]any{
		"did": "did:key:z6Mk", "email": testEmail,
	})
	if w.Code != http.StatusUnprocessableEntity {
		t.Fatalf("expected 422, got %d", w.Code)
	}
	if bodyJSON(t, w)["error"] != "invalid_did" {
		t.Fatalf("unexpected error: %v", bodyJSON(t, w))
	}
}

func TestPassportChallengeAcceptsSupportedAppDIDs(t *testing.T) {
	for _, did := range []string{
		"did:elix:abcdefghijklmnopqrstuvwxyz",
		"did:key:z6MkrJVnaZkeFzdQyR9zBCKaYJ6KQ9ZJQ1J5VfJvTrMxXg9B",
	} {
		t.Run(did[:7], func(t *testing.T) {
			h := newTestHandler(t)
			configurePassportChallengeVerifier(h)
			w := call(h, http.MethodPost, "/api/v1/vc/passport/challenges", map[string]any{
				"did": did,
			})
			if w.Code != http.StatusCreated {
				t.Fatalf("expected 201 for %s, got %d: %s", did, w.Code, w.Body)
			}
		})
	}
}

func TestIssue_ReturnsSignedEmailCredential(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodPost, "/api/v1/vc/issue", map[string]any{
		"did": testDID, "email": testEmail, "otp": getOTP(t, h),
	})
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body)
	}
	vcMap, ok := bodyJSON(t, w)["vc"].(map[string]any)
	if !ok {
		t.Fatalf("expected vc key, got %v", bodyJSON(t, w))
	}
	types, _ := vcMap["type"].([]any)
	foundEmail := false
	for _, v := range types {
		if v == "EmailCredential" {
			foundEmail = true
		}
		if v == "TrisAuraHumanityCredential" {
			t.Fatalf("Email OTP must not issue TrisAuraHumanityCredential, got %v", types)
		}
	}
	if !foundEmail {
		t.Fatalf("expected EmailCredential type, got %v", types)
	}
	cs, _ := vcMap["credentialSubject"].(map[string]any)
	if cs["humanVerified"] == true {
		t.Fatalf("Email OTP must not set humanVerified=true, got %v", cs)
	}
	if cs["assuranceMethod"] != "email_otp" {
		t.Fatalf("expected email_otp assurance method, got %v", cs)
	}
	if vcMap["proof"] == nil {
		t.Fatal("expected proof in issued credential")
	}
}

func TestIssue_OTPSingleUse(t *testing.T) {
	h := newTestHandler(t)
	code := getOTP(t, h)

	issue := map[string]any{"did": testDID, "email": testEmail, "otp": code}
	first := call(h, http.MethodPost, "/api/v1/vc/issue", issue)
	if first.Code != http.StatusOK {
		t.Fatalf("first issue failed: %d %s", first.Code, first.Body)
	}
	second := call(h, http.MethodPost, "/api/v1/vc/issue", issue)
	if second.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on reuse, got %d", second.Code)
	}
	if bodyJSON(t, second)["error"] != "invalid_otp" {
		t.Fatalf("expected invalid_otp, got %v", bodyJSON(t, second))
	}
}

func TestIssue_WrongOTP(t *testing.T) {
	h := newTestHandler(t)
	getOTP(t, h) // issue but discard
	w := call(h, http.MethodPost, "/api/v1/vc/issue", map[string]any{
		"did": testDID, "email": testEmail, "otp": "000000",
	})
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401, got %d", w.Code)
	}
}

func TestIssue_EmailCredentialCanBeReissued(t *testing.T) {
	h := newTestHandler(t)

	first := call(h, http.MethodPost, "/api/v1/vc/issue", map[string]any{
		"did": testDID, "email": testEmail, "otp": getOTP(t, h),
	})
	if first.Code != http.StatusOK {
		t.Fatalf("first issue failed: %d %s", first.Code, first.Body)
	}

	second := call(h, http.MethodPost, "/api/v1/vc/issue", map[string]any{
		"did": testDID, "email": testEmail, "otp": getOTP(t, h),
	})
	if second.Code != http.StatusOK {
		t.Fatalf("expected second contact credential 200, got %d: %s", second.Code, second.Body)
	}
	vcMap, ok := bodyJSON(t, second)["vc"].(map[string]any)
	if !ok {
		t.Fatalf("expected vc key, got %v", bodyJSON(t, second))
	}
	types, _ := vcMap["type"].([]any)
	for _, typ := range types {
		if typ == "TrisAuraHumanityCredential" {
			t.Fatalf("Email OTP must not issue TrisAuraHumanityCredential, got %v", types)
		}
	}
}

func TestPassportIssue_ReturnsPassportCredentialWithoutPassportIdentifiers(t *testing.T) {
	h := newTestHandler(t)
	configurePassportVerifier(h)
	w := call(h, http.MethodPost, "/api/v1/vc/passport/issue", map[string]any{
		"did":                   testDID,
		"nationality":           "TWN",
		"national_id_hash":      "national-id-hash-abc123",
		"passport_number_hash":  "passport-number-hash-abc123",
		"zkp_proof":             "proof-abc123",
		"zkp_circuit_version":   "passport_v1_dev",
		"verification_key_hash": "sha256:dev-passport-v1-placeholder",
	})
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body)
	}
	credentials, ok := bodyJSON(t, w)["credentials"].([]any)
	if !ok || len(credentials) != 3 {
		t.Fatalf("expected humanity, nationality, and age credentials, got %v", bodyJSON(t, w))
	}
	humanityMap := credentials[0].(map[string]any)
	humanitySubject, _ := humanityMap["credentialSubject"].(map[string]any)
	if humanitySubject["humanVerified"] != true {
		t.Fatalf("expected passport humanity credential, got %v", humanitySubject)
	}
	if _, ok := humanitySubject["nationality"]; ok {
		t.Fatalf("humanity credential must not disclose nationality: %v", humanitySubject)
	}
	vcMap := credentials[1].(map[string]any)
	cs, _ := vcMap["credentialSubject"].(map[string]any)
	if cs["nationality"] != "TWN" || cs["nationalityVerified"] != true {
		t.Fatalf("expected nationality claim, got %v", cs)
	}
	if cs["assuranceMethod"] != "passport_nfc" {
		t.Fatalf("expected passport_nfc method, got %v", cs)
	}
	for _, prohibited := range []string{"documentNumber", "passportNumber", "passportLocalUniqueId", "passportUid", "passport_uid", "nationalIdHash", "national_id_hash", "passportNumberHash", "passport_number_hash"} {
		if _, ok := cs[prohibited]; ok {
			t.Fatalf("credentialSubject must not contain %q", prohibited)
		}
	}
}

func TestPassportIssue_AcceptsSupportedNonTaiwanNationality(t *testing.T) {
	h := newTestHandler(t)
	configurePassportVerifier(h)
	w := call(h, http.MethodPost, "/api/v1/vc/passport/issue", map[string]any{
		"did":                   testDID,
		"nationality":           "JPN",
		"passport_number_hash":  "passport-number-hash-jpn",
		"zkp_proof":             "proof-jpn",
		"zkp_circuit_version":   "passport_v1_dev",
		"verification_key_hash": "sha256:dev-passport-v1-placeholder",
	})
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 for supported JPN passport, got %d: %s", w.Code, w.Body)
	}
	credentials := bodyJSON(t, w)["credentials"].([]any)
	nationalityVC := credentials[1].(map[string]any)
	subject := nationalityVC["credentialSubject"].(map[string]any)
	if subject["nationality"] != "JPN" {
		t.Fatalf("expected JPN nationality credential, got %v", subject)
	}
	ageVC := credentials[2].(map[string]any)
	if ageVC["credentialSubject"].(map[string]any)["ageOver18"] != true {
		t.Fatalf("age predicate must be nationality-independent: %v", ageVC)
	}
}

func TestPassportIssue_DoesNotResignCompletedCredentialBundle(t *testing.T) {
	h := newTestHandler(t)
	configurePassportVerifier(h)
	body := map[string]any{
		"did":                   testDID,
		"nationality":           "TWN",
		"national_id_hash":      "national-id-hash-abc123",
		"passport_number_hash":  "passport-number-hash-abc123",
		"zkp_proof":             "proof-abc123",
		"zkp_circuit_version":   "passport_v1_dev",
		"verification_key_hash": "sha256:dev-passport-v1-placeholder",
	}
	first := call(h, http.MethodPost, "/api/v1/vc/passport/issue", body)
	if first.Code != http.StatusOK {
		t.Fatalf("first issue failed: %d %s", first.Code, first.Body)
	}
	second := call(h, http.MethodPost, "/api/v1/vc/passport/issue", body)
	if second.Code != http.StatusConflict {
		t.Fatalf("expected 409 on repeat issuance, got %d: %s", second.Code, second.Body)
	}
	if bodyJSON(t, second)["error"] != "personhood_already_bound" {
		t.Fatalf("expected personhood_already_bound, got %v", bodyJSON(t, second))
	}
}

func TestPassportChallengeIsRequiredAndCannotBeReplayed(t *testing.T) {
	h := newTestHandler(t)
	configurePassportChallengeVerifier(h)
	start := call(h, http.MethodPost, "/api/v1/vc/passport/challenges", map[string]any{
		"did": testDID,
	})
	if start.Code != http.StatusCreated {
		t.Fatalf("challenge failed: %d %s", start.Code, start.Body)
	}
	challenge := bodyJSON(t, start)
	body := map[string]any{
		"did":                   testDID,
		"challenge_id":          challenge["challenge_id"],
		"challenge_nonce":       challenge["nonce"],
		"nationality":           "TWN",
		"national_id_hash":      "national-id-hash-challenge",
		"passport_number_hash":  "passport-number-hash-challenge",
		"zkp_proof":             "proof-abc123",
		"zkp_circuit_version":   "0.20.0",
		"verification_key_hash": "sha256:pinned-key",
	}
	first := call(h, http.MethodPost, "/api/v1/vc/passport/issue", body)
	if first.Code != http.StatusOK {
		t.Fatalf("first issue failed: %d %s", first.Code, first.Body)
	}
	replay := call(h, http.MethodPost, "/api/v1/vc/passport/issue", body)
	if replay.Code != http.StatusUnauthorized || bodyJSON(t, replay)["error"] != "invalid_passport_challenge" {
		t.Fatalf("replay was not rejected as challenge replay: %d %s", replay.Code, replay.Body)
	}
}

func TestPassportChallengeRejectsWrongDID(t *testing.T) {
	h := newTestHandler(t)
	configurePassportChallengeVerifier(h)
	start := call(h, http.MethodPost, "/api/v1/vc/passport/challenges", map[string]any{"did": testDID})
	challenge := bodyJSON(t, start)
	response := call(h, http.MethodPost, "/api/v1/vc/passport/issue", map[string]any{
		"did":                   "did:plc:bcdefghijklmnopq",
		"challenge_id":          challenge["challenge_id"],
		"challenge_nonce":       challenge["nonce"],
		"nationality":           "TWN",
		"national_id_hash":      "national-id-hash-challenge",
		"passport_number_hash":  "passport-number-hash-challenge",
		"zkp_proof":             "proof-abc123",
		"zkp_circuit_version":   "0.20.0",
		"verification_key_hash": "sha256:pinned-key",
	})
	if response.Code != http.StatusUnauthorized || bodyJSON(t, response)["error"] != "invalid_passport_challenge" {
		t.Fatalf("wrong DID accepted: %d %s", response.Code, response.Body)
	}
}

func TestPassportIssue_RejectsWhenVerifierIsUnconfigured(t *testing.T) {
	h := newTestHandler(t)
	w := call(h, http.MethodPost, "/api/v1/vc/passport/issue", map[string]any{
		"did":                   testDID,
		"nationality":           "TWN",
		"national_id_hash":      "national-id-hash-abc123",
		"passport_number_hash":  "passport-number-hash-abc123",
		"zkp_proof":             "proof-abc123",
		"zkp_circuit_version":   "passport_v1_dev",
		"verification_key_hash": "sha256:dev-passport-v1-placeholder",
	})
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503, got %d: %s", w.Code, w.Body)
	}
	if bodyJSON(t, w)["error"] != "passport_verifier_unconfigured" {
		t.Fatalf("unexpected error: %v", bodyJSON(t, w))
	}
}

func TestPassportIssue_RejectsDuplicatePassportBinding(t *testing.T) {
	h := newTestHandler(t)
	configurePassportVerifier(h)
	body := map[string]any{
		"did":                   testDID,
		"nationality":           "TWN",
		"national_id_hash":      "national-id-hash-abc123",
		"passport_number_hash":  "passport-number-hash-abc123",
		"zkp_proof":             "proof-abc123",
		"zkp_circuit_version":   "passport_v1_dev",
		"verification_key_hash": "sha256:dev-passport-v1-placeholder",
	}

	first := call(h, http.MethodPost, "/api/v1/vc/passport/issue", body)
	if first.Code != http.StatusOK {
		t.Fatalf("first issue failed: %d %s", first.Code, first.Body)
	}

	second := call(h, http.MethodPost, "/api/v1/vc/passport/issue", body)
	if second.Code != http.StatusConflict {
		t.Fatalf("expected 409, got %d: %s", second.Code, second.Body)
	}
	if bodyJSON(t, second)["error"] != "personhood_already_bound" {
		t.Fatalf("unexpected error: %v", bodyJSON(t, second))
	}
}

func TestPassportIssue_DoesNotTreatLegacyProviderSubjectAsNationalID(t *testing.T) {
	now := time.Date(2026, 5, 5, 12, 0, 0, 0, time.UTC)
	h := newTWHandler(t, now)
	configurePassportVerifier(h)
	start := call(h, http.MethodPost, "/api/v1/vc/tw/start", map[string]any{
		"did": testDID, "email": testEmail,
	})
	if start.Code != http.StatusOK {
		t.Fatalf("tw start failed: %d %s", start.Code, start.Body)
	}
	startBody := bodyJSON(t, start)
	offerID := startBody["offer_id"].(string)
	state := startBody["state"].(string)
	callback := call(h, http.MethodPost, "/api/v1/vc/tw/callback", contractCallbackBody("provider-secret", "trisaura-issuer", provider.ProviderAssertion{
		State:           state,
		ProviderSubject: "subject-1",
		ExpiresAt:       now.Add(5 * time.Minute),
	}))
	if callback.Code != http.StatusOK {
		t.Fatalf("tw callback failed: %d %s", callback.Code, callback.Body)
	}
	if first := call(h, http.MethodPost, "/api/v1/vc/tw/issue", map[string]any{
		"did": testDID, "email": testEmail, "offer_id": offerID,
	}); first.Code != http.StatusOK {
		t.Fatalf("tw issue failed: %d %s", first.Code, first.Body)
	}

	body := map[string]any{
		"did":         "did:plc:bcdefghijklmnopq",
		"nationality": "TWN",
		"national_id_hash": commitment.Compute(
			testPepper,
			"subject-1",
			"tw_natural_person_certificate",
		),
		"passport_number_hash":  "passport-number-hash-abc123",
		"zkp_proof":             "proof-abc123",
		"zkp_circuit_version":   "passport_v1_dev",
		"verification_key_hash": "sha256:dev-passport-v1-placeholder",
	}

	response := call(h, http.MethodPost, "/api/v1/vc/passport/issue", body)
	if response.Code != http.StatusOK {
		t.Fatalf("legacy provider subject must not impersonate a national-ID binding: %d %s", response.Code, response.Body)
	}
}
