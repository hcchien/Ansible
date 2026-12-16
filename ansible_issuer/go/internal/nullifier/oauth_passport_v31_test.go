package nullifier

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/trisaura/ansible_issuer/internal/commitment"
	"github.com/trisaura/ansible_issuer/internal/vc"
)

type fakeOAuthExchanger struct {
	identity OAuthIdentity
	err      error
}

func (f fakeOAuthExchanger) Exchange(_ context.Context, _ string, _ OAuthProviderConfig, _, _, _ string) (OAuthIdentity, error) {
	return f.identity, f.err
}

func TestOAuthNullifierGoogleDeduplicationAndZeroPII(t *testing.T) {
	peppers := commitment.Set{Primary: "test-pepper-v31-primary-secret-key-32bytes"}
	engine := NewEngine(peppers, NewMemoryStore())
	oauthSvc := NewOAuthService(
		engine,
		map[string]OAuthProviderConfig{
			"google": {ClientID: "g-cid", ClientSecret: "g-secret"},
			"github": {ClientID: "gh-cid", ClientSecret: "gh-secret", MinAccountAgeDays: 30},
		},
		fakeOAuthExchanger{
			identity: OAuthIdentity{
				Provider:       "google",
				ProviderUserID: "110248495921238986420",
				VerifiedEmails: []string{"example@gmail.com"},
				EmailVerified:  true,
			},
		},
		false,
	)
	smsSvc := NewSMSService(engine, DefaultCarrierPolicy{}, nil, true)
	passportSvc := NewPassportService(engine, nil)
	h := NewHandler(engine, smsSvc, passportSvc, "svc-secret", "admin-secret").WithOAuth(oauthSvc)
	mux := http.NewServeMux()
	h.Register(mux)

	// 1. Start Google OAuth for account 1
	startReq := httptest.NewRequest(http.MethodPost, "/api/v3/verify/oauth/start",
		bytes.NewBufferString(`{"provider":"google","account_id":"did:elix:zacc1","redirect_uri":"https://elix.cool/oauth/callback"}`))
	startReq.Header.Set("Authorization", "Bearer svc-secret")
	startRec := httptest.NewRecorder()
	mux.ServeHTTP(startRec, startReq)
	if startRec.Code != http.StatusCreated {
		t.Fatalf("expected 201, got %d: %s", startRec.Code, startRec.Body.String())
	}
	var startResp OAuthStartResult
	if err := json.Unmarshal(startRec.Body.Bytes(), &startResp); err != nil {
		t.Fatalf("decode start: %v", err)
	}
	if !strings.Contains(startResp.AuthorizeURL, "code_challenge_method=S256") {
		t.Fatalf("expected PKCE S256 in authorize_url, got %s", startResp.AuthorizeURL)
	}

	// 2. Complete Google OAuth for account 1
	compBody, _ := json.Marshal(map[string]any{
		"provider":     "google",
		"account_id":   "did:elix:zacc1",
		"code":         "code-123",
		"state":        startResp.State,
		"redirect_uri": "https://elix.cool/oauth/callback",
	})
	compReq := httptest.NewRequest(http.MethodPost, "/api/v3/verify/oauth/complete", bytes.NewReader(compBody))
	compReq.Header.Set("Authorization", "Bearer svc-secret")
	compRec := httptest.NewRecorder()
	mux.ServeHTTP(compRec, compReq)
	if compRec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", compRec.Code, compRec.Body.String())
	}
	if strings.Contains(compRec.Body.String(), "nullifier_hash") || strings.Contains(compRec.Body.String(), "110248495921238986420") {
		t.Fatalf("response leaked sensitive fields: %s", compRec.Body.String())
	}
	var compResp map[string]any
	_ = json.Unmarshal(compRec.Body.Bytes(), &compResp)
	if compResp["source"] != "oauth_google" || int(compResp["trust_tier"].(float64)) != 1 {
		t.Fatalf("unexpected complete response: %#v", compResp)
	}

	// 3. Same Google sub on second account must fail with 409 Conflict
	start2, err := oauthSvc.Start(context.Background(), "google", "did:elix:zacc2", "https://elix.cool/oauth/callback")
	if err != nil {
		t.Fatalf("start2: %v", err)
	}
	comp2Body, _ := json.Marshal(map[string]any{
		"provider":     "google",
		"account_id":   "did:elix:zacc2",
		"code":         "code-456",
		"state":        start2.State,
		"redirect_uri": "https://elix.cool/oauth/callback",
	})
	comp2Req := httptest.NewRequest(http.MethodPost, "/api/v3/verify/oauth/complete", bytes.NewReader(comp2Body))
	comp2Req.Header.Set("Authorization", "Bearer svc-secret")
	comp2Rec := httptest.NewRecorder()
	mux.ServeHTTP(comp2Rec, comp2Req)
	if comp2Rec.Code != http.StatusConflict {
		t.Fatalf("expected 409 duplicate binding, got %d: %s", comp2Rec.Code, comp2Rec.Body.String())
	}
}

func TestOAuthGitHubMinAgeAndFailClosedUnconfigured(t *testing.T) {
	peppers := commitment.Set{Primary: "test-pepper-v31-primary-secret-key-32bytes"}
	engine := NewEngine(peppers, NewMemoryStore())
	now := time.Date(2026, 12, 9, 12, 0, 0, 0, time.UTC)

	// Unconfigured provider fails closed in non-mock mode
	unconf := NewOAuthService(engine, map[string]OAuthProviderConfig{}, nil, false)
	if _, err := unconf.Start(context.Background(), "google", "did:elix:z1", "https://elix.cool/oauth/callback"); err != ErrOAuthProviderUnconfigured {
		t.Fatalf("expected ErrOAuthProviderUnconfigured, got %v", err)
	}

	// GitHub account younger than 30 days rejected
	ghSvc := NewOAuthService(
		engine,
		map[string]OAuthProviderConfig{
			"github": {ClientID: "gh-cid", ClientSecret: "gh-secret", MinAccountAgeDays: 30},
		},
		fakeOAuthExchanger{
			identity: OAuthIdentity{
				Provider:       "github",
				ProviderUserID: "99887766",
				EmailVerified:  true,
				AccountCreated: now.Add(-3 * 24 * time.Hour),
			},
		},
		false,
	).WithClock(func() time.Time { return now })

	st, err := ghSvc.Start(context.Background(), "github", "did:elix:zgh1", "https://elix.cool/oauth/callback")
	if err != nil {
		t.Fatalf("start github: %v", err)
	}
	if _, err := ghSvc.Complete(context.Background(), "github", "did:elix:zgh1", "code-gh", st.State, "https://elix.cool/oauth/callback", false); err != ErrOAuthAccountTooNew {
		t.Fatalf("expected ErrOAuthAccountTooNew, got %v", err)
	}
}

func TestHTTPPassportVerifierDerivesAttributesAndIssuesSilentVCs(t *testing.T) {
	verifierServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/verify" || r.Method != http.MethodPost {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		var payload map[string]any
		_ = json.NewDecoder(r.Body).Decode(&payload)
		if payload["did"] != "did:elix:zpass1" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		binding := computePassportChallengeBinding(
			stringField(payload, "challenge_id"),
			stringField(payload, "challenge_nonce"),
			stringField(payload, "did"),
			stringField(payload, "challenge_issuer"),
			stringField(payload, "challenge_scope"),
		)
		writeJSON(w, http.StatusOK, map[string]any{
			"verified":                 true,
			"challenge_binding":        binding,
			"nationality":              "TWN",
			"personhood_binding_input": "zkp-scoped-person-987654",
			"passport_number_hash":     "hash-p-123",
			"age_over_18":              true,
		})
	}))
	defer verifierServer.Close()

	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("ed25519 key: %v", err)
	}
	issuer, err := vc.NewIssuer(vc.Config{
		IssuerDID:  "did:web:issuer.elix.cool",
		IssuerURL:  "https://issuer.elix.cool",
		PrivKeyHex: hex.EncodeToString(priv.Seed()),
		TTLDays:    90,
	}, vc.NewStore())
	if err != nil {
		t.Fatalf("new issuer: %v", err)
	}

	httpVerifier, err := NewHTTPPassportProofVerifier(verifierServer.URL, "https://issuer.elix.cool", verifierServer.Client())
	if err != nil {
		t.Fatalf("new http verifier: %v", err)
	}

	peppers := commitment.Set{Primary: "test-pepper-v31-primary-secret-key-32bytes"}
	engine := NewEngine(peppers, NewMemoryStore())
	passportSvc := NewPassportService(engine, httpVerifier, issuer).WithChallenges(NewMemoryPassportChallengeStore(), "https://issuer.elix.cool")
	smsSvc := NewSMSService(engine, DefaultCarrierPolicy{}, nil, true)
	h := NewHandler(engine, smsSvc, passportSvc, "svc-secret", "admin-secret")
	mux := http.NewServeMux()
	h.Register(mux)

	// 1. Issue single-use passport challenge
	chReq := httptest.NewRequest(http.MethodPost, "/api/v3/verify/passport/challenge",
		bytes.NewBufferString(`{"account_id":"did:elix:zpass1"}`))
	chReq.Header.Set("Authorization", "Bearer svc-secret")
	chRec := httptest.NewRecorder()
	mux.ServeHTTP(chRec, chReq)
	if chRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 challenge, got %d: %s", chRec.Code, chRec.Body.String())
	}
	var challenge PassportChallenge
	if err := json.Unmarshal(chRec.Body.Bytes(), &challenge); err != nil {
		t.Fatalf("unmarshal challenge: %v", err)
	}

	// 2. Complete verification with single-use challenge
	compPayload, _ := json.Marshal(map[string]any{
		"account_id": "did:elix:zpass1",
		"proof_envelope": map[string]any{
			"proof_envelope":   map[string]any{"proofs": []any{}, "query_result": map[string]any{}},
			"challenge_id":     challenge.ChallengeID,
			"challenge_nonce":  challenge.Nonce,
			"challenge_issuer": challenge.Issuer,
			"challenge_scope":  challenge.Scope,
			"nationality":      "TWN",
			"circuit_version":  "0.20.0",
		},
	})
	req := httptest.NewRequest(http.MethodPost, "/api/v3/verify/passport/complete", bytes.NewReader(compPayload))
	req.Header.Set("Authorization", "Bearer svc-secret")
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", rec.Code, rec.Body.String())
	}

	// 3. Replaying the same consumed challenge MUST fail with 401
	replayReq := httptest.NewRequest(http.MethodPost, "/api/v3/verify/passport/complete", bytes.NewReader(compPayload))
	replayReq.Header.Set("Authorization", "Bearer svc-secret")
	replayRec := httptest.NewRecorder()
	mux.ServeHTTP(replayRec, replayReq)
	if replayRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on replayed challenge, got %d: %s", replayRec.Code, replayRec.Body.String())
	}
	bodyStr := rec.Body.String()
	if strings.Contains(bodyStr, "nullifier_hash") || strings.Contains(bodyStr, "zkp-scoped-person-987654") {
		t.Fatalf("passport response leaked nullifier or scoped input: %s", bodyStr)
	}

	var resp struct {
		Verified           bool              `json:"verified"`
		TrustTier          int               `json:"trust_tier"`
		VerifiedAttributes []string          `json:"verified_attributes"`
		SilentCredentials  []map[string]any  `json:"silent_credentials"`
		ExpiresAt          *time.Time        `json:"expires_at"`
		AttributeExpiresAt map[string]string `json:"attribute_expires_at"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if !resp.Verified || resp.TrustTier != 2 {
		t.Fatalf("expected verified tier 2, got %+v", resp)
	}
	if len(resp.VerifiedAttributes) != 2 || resp.VerifiedAttributes[0] != "twn_citizen" || resp.VerifiedAttributes[1] != "age_18_plus" {
		t.Fatalf("expected [twn_citizen age_18_plus], got %v", resp.VerifiedAttributes)
	}
	if len(resp.SilentCredentials) != 3 {
		t.Fatalf("expected 3 minimal-disclosure Silent Wallet VCs (Humanity, Nationality, AgeOver18), got %d", len(resp.SilentCredentials))
	}
	if resp.ExpiresAt == nil || !resp.ExpiresAt.After(time.Now()) || len(resp.AttributeExpiresAt) != 2 {
		t.Fatalf("expected issuer-derived qualification validity, got %v %v", resp.ExpiresAt, resp.AttributeExpiresAt)
	}
	if resp.ExpiresAt.Format(time.RFC3339) != resp.SilentCredentials[0]["validUntil"] {
		t.Fatal("human qualification expiry must match issuer validity")
	}
}
