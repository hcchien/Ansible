package nullifier

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/trisaura/ansible_issuer/internal/commitment"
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

	h := NewHandler(engine, smsSvc, "svc-secret", "admin-secret").WithOAuth(oauthSvc)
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
