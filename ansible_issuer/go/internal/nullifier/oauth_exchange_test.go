package nullifier

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestGitHubExchangeUsesVerifiedEmailsAndPKCE(t *testing.T) {
	unverifiedOnly := false
	emailCalls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/token":
			if err := r.ParseForm(); err != nil {
				t.Error(err)
			}
			if r.Form.Get("code_verifier") != "pkce-verifier" {
				t.Error("missing PKCE verifier")
			}
			json.NewEncoder(w).Encode(map[string]string{"access_token": "ephemeral-token"})
		case "/user":
			json.NewEncoder(w).Encode(map[string]any{"id": 123, "created_at": "2020-01-01T00:00:00Z", "email": "untrusted-public@example.org"})
		case "/user/emails":
			emailCalls++
			if r.Header.Get("Authorization") != "Bearer ephemeral-token" {
				t.Error("missing authenticated email request")
			}
			json.NewEncoder(w).Encode([]map[string]any{{"email": "confirmed@gmail.com", "verified": !unverifiedOnly}, {"email": "unverified@example.org", "verified": false}})
		default:
			w.WriteHeader(404)
		}
	}))
	defer server.Close()
	x := HTTPOAuthExchanger{Client: server.Client()}
	cfg := OAuthProviderConfig{ClientID: "client", ClientSecret: "secret", TokenURL: server.URL + "/token", UserInfoURL: server.URL + "/user"}
	identity, err := x.Exchange(context.Background(), "github", cfg, "code", "pkce-verifier", "https://elix.cool/oauth/callback")
	if err != nil {
		t.Fatal(err)
	}
	if len(identity.VerifiedEmails) != 1 || identity.VerifiedEmails[0] != "confirmed@gmail.com" || identity.ProviderUserID != "123" {
		t.Fatal("trusted unverified profile data")
	}
	unverifiedOnly = true
	if _, err := x.Exchange(context.Background(), "github", cfg, "code", "pkce-verifier", "https://elix.cool/oauth/callback"); !errors.Is(err, ErrOAuthEmailNotVerified) {
		t.Fatal("accepted unverified emails")
	}
	if emailCalls != 2 {
		t.Fatal("did not request verified email endpoint")
	}
}
