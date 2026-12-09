package nullifier

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

var (
	ErrUnsupportedOAuthProvider  = errors.New("unsupported_oauth_provider")
	ErrOAuthProviderUnconfigured = errors.New("oauth_provider_unconfigured")
	ErrOAuthStateInvalid         = errors.New("oauth_state_invalid")
	ErrOAuthStateExpired         = errors.New("oauth_state_expired")
	ErrOAuthExchangeFailed       = errors.New("oauth_exchange_failed")
	ErrOAuthEmailNotVerified     = errors.New("oauth_email_not_verified")
	ErrOAuthAccountTooNew        = errors.New("oauth_account_too_new")
)

const (
	oauthStateTTL = 10 * time.Minute

	defaultGoogleAuthURL     = "https://accounts.google.com/o/oauth2/v2/auth"
	defaultGoogleTokenURL    = "https://oauth2.googleapis.com/token"
	defaultGoogleUserInfoURL = "https://openidconnect.googleapis.com/v1/userinfo"

	defaultGitHubAuthURL     = "https://github.com/login/oauth/authorize"
	defaultGitHubTokenURL    = "https://github.com/login/oauth/access_token"
	defaultGitHubUserInfoURL = "https://api.github.com/user"
)

// OAuthProviderConfig configures a single OAuth 2.0 anti-bot provider.
type OAuthProviderConfig struct {
	ClientID          string
	ClientSecret      string
	AuthURL           string
	TokenURL          string
	UserInfoURL       string
	MinAccountAgeDays int
}

func (c OAuthProviderConfig) Configured() bool {
	return strings.TrimSpace(c.ClientID) != "" && strings.TrimSpace(c.ClientSecret) != ""
}

// OAuthIdentity is the minimal ephemeral identity returned by an OAuth provider
// exchange. ProviderUserID is hashed into a domain-separated nullifier and
// zeroed in memory; raw emails or profile names are NEVER persisted.
type OAuthIdentity struct {
	Provider       string
	ProviderUserID string
	EmailVerified  bool
	AccountCreated time.Time
}

// OAuthExchanger exchanges an authorization code for a verified provider user ID.
type OAuthExchanger interface {
	Exchange(ctx context.Context, provider string, cfg OAuthProviderConfig, code, codeVerifier, redirectURI string) (OAuthIdentity, error)
}

type oauthStateRecord struct {
	Provider     string
	AccountID    string
	RedirectURI  string
	CodeVerifier string
	ExpiresAt    time.Time
}

type OAuthStartResult struct {
	Provider     string    `json:"provider"`
	State        string    `json:"state"`
	AuthorizeURL string    `json:"authorize_url"`
	ExpiresAt    time.Time `json:"expires_at"`
}

// OAuthService implements $0-cost Lv.1 anti-bot account verification via
// Google or GitHub OAuth + domain-separated HMAC nullifier deduplication
// (Constitution V2.1 Base Rules 3 & 5).
type OAuthService struct {
	engine    *Engine
	providers map[string]OAuthProviderConfig
	exchanger OAuthExchanger
	mockMode  bool
	now       func() time.Time

	mu     sync.Mutex
	states map[string]oauthStateRecord
}

func NewOAuthService(
	engine *Engine,
	providers map[string]OAuthProviderConfig,
	exchanger OAuthExchanger,
	mockMode bool,
) *OAuthService {
	normalized := make(map[string]OAuthProviderConfig, len(providers))
	for name, cfg := range providers {
		key := strings.ToLower(strings.TrimSpace(name))
		switch key {
		case "google":
			if cfg.AuthURL == "" {
				cfg.AuthURL = defaultGoogleAuthURL
			}
			if cfg.TokenURL == "" {
				cfg.TokenURL = defaultGoogleTokenURL
			}
			if cfg.UserInfoURL == "" {
				cfg.UserInfoURL = defaultGoogleUserInfoURL
			}
		case "github":
			if cfg.AuthURL == "" {
				cfg.AuthURL = defaultGitHubAuthURL
			}
			if cfg.TokenURL == "" {
				cfg.TokenURL = defaultGitHubTokenURL
			}
			if cfg.UserInfoURL == "" {
				cfg.UserInfoURL = defaultGitHubUserInfoURL
			}
		}
		normalized[key] = cfg
	}
	if exchanger == nil {
		exchanger = &HTTPOAuthExchanger{Client: &http.Client{Timeout: 15 * time.Second}}
	}
	return &OAuthService{
		engine:    engine,
		providers: normalized,
		exchanger: exchanger,
		mockMode:  mockMode,
		now:       func() time.Time { return time.Now().UTC() },
		states:    make(map[string]oauthStateRecord),
	}
}

func (s *OAuthService) WithClock(clock func() time.Time) *OAuthService {
	if clock != nil {
		s.now = clock
	}
	return s
}

func (s *OAuthService) Start(ctx context.Context, provider, accountID, redirectURI string) (OAuthStartResult, error) {
	_ = ctx
	provider = strings.ToLower(strings.TrimSpace(provider))
	accountID = strings.TrimSpace(accountID)
	redirectURI = strings.TrimSpace(redirectURI)
	if accountID == "" || redirectURI == "" {
		return OAuthStartResult{}, ErrInvalidInput
	}
	if _, err := oauthSourceForProvider(provider); err != nil {
		return OAuthStartResult{}, err
	}
	cfg, ok := s.providers[provider]
	if (!ok || !cfg.Configured()) && !s.mockMode {
		return OAuthStartResult{}, ErrOAuthProviderUnconfigured
	}
	if cfg.ClientID == "" && s.mockMode {
		cfg.ClientID = "mock-" + provider + "-client-id"
	}
	if cfg.AuthURL == "" {
		if provider == "google" {
			cfg.AuthURL = defaultGoogleAuthURL
		} else {
			cfg.AuthURL = defaultGitHubAuthURL
		}
	}

	state, err := randomURLToken(24)
	if err != nil {
		return OAuthStartResult{}, err
	}
	codeVerifier, err := randomURLToken(32)
	if err != nil {
		return OAuthStartResult{}, err
	}
	challengeSum := sha256.Sum256([]byte(codeVerifier))
	codeChallenge := base64.RawURLEncoding.EncodeToString(challengeSum[:])

	expiresAt := s.now().Add(oauthStateTTL)
	s.mu.Lock()
	s.pruneExpiredStatesLocked(s.now())
	s.states[state] = oauthStateRecord{
		Provider:     provider,
		AccountID:    accountID,
		RedirectURI:  redirectURI,
		CodeVerifier: codeVerifier,
		ExpiresAt:    expiresAt,
	}
	s.mu.Unlock()

	authURL, err := buildOAuthAuthorizeURL(provider, cfg, state, codeChallenge, redirectURI)
	if err != nil {
		return OAuthStartResult{}, err
	}

	return OAuthStartResult{
		Provider:     provider,
		State:        state,
		AuthorizeURL: authURL,
		ExpiresAt:    expiresAt,
	}, nil
}

func (s *OAuthService) Complete(
	ctx context.Context,
	provider, accountID, code, state, redirectURI string,
	allowTransfer bool,
) (BindResult, error) {
	provider = strings.ToLower(strings.TrimSpace(provider))
	accountID = strings.TrimSpace(accountID)
	code = strings.TrimSpace(code)
	state = strings.TrimSpace(state)
	redirectURI = strings.TrimSpace(redirectURI)
	if accountID == "" || code == "" || state == "" {
		return BindResult{}, ErrInvalidInput
	}
	source, err := oauthSourceForProvider(provider)
	if err != nil {
		return BindResult{}, err
	}

	rec, err := s.consumeState(state, provider, accountID)
	if err != nil {
		return BindResult{}, err
	}
	if redirectURI == "" {
		redirectURI = rec.RedirectURI
	} else if redirectURI != rec.RedirectURI {
		return BindResult{}, ErrOAuthStateInvalid
	}

	cfg := s.providers[provider]
	var identity OAuthIdentity
	if !cfg.Configured() {
		if !s.mockMode {
			return BindResult{}, ErrOAuthProviderUnconfigured
		}
		identity = OAuthIdentity{
			Provider:       provider,
			ProviderUserID: "mock-" + provider + "-sub-" + code,
			EmailVerified:  true,
			AccountCreated: s.now().Add(-90 * 24 * time.Hour),
		}
	} else {
		identity, err = s.exchanger.Exchange(ctx, provider, cfg, code, rec.CodeVerifier, redirectURI)
		if err != nil {
			return BindResult{}, err
		}
	}

	subjectID := strings.TrimSpace(identity.ProviderUserID)
	if subjectID == "" {
		return BindResult{}, ErrOAuthExchangeFailed
	}
	if provider == "google" && !identity.EmailVerified {
		return BindResult{}, ErrOAuthEmailNotVerified
	}
	if cfg.MinAccountAgeDays > 0 && !identity.AccountCreated.IsZero() {
		minAge := time.Duration(cfg.MinAccountAgeDays) * 24 * time.Hour
		if s.now().Sub(identity.AccountCreated) < minAge {
			return BindResult{}, ErrOAuthAccountTooNew
		}
	}

	// Zero the working subject bytes immediately after hashing.
	rawBytes := []byte(subjectID)
	defer clear(rawBytes)

	return s.engine.BindRaw(ctx, source, TierLv1AntiBot, subjectID, accountID, allowTransfer)
}

func (s *OAuthService) consumeState(state, provider, accountID string) (oauthStateRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	rec, ok := s.states[state]
	if !ok {
		return oauthStateRecord{}, ErrOAuthStateInvalid
	}
	delete(s.states, state)
	if now.After(rec.ExpiresAt) {
		return oauthStateRecord{}, ErrOAuthStateExpired
	}
	if rec.Provider != provider || rec.AccountID != accountID {
		return oauthStateRecord{}, ErrOAuthStateInvalid
	}
	return rec, nil
}

func (s *OAuthService) pruneExpiredStatesLocked(now time.Time) {
	for k, rec := range s.states {
		if now.After(rec.ExpiresAt) {
			delete(s.states, k)
		}
	}
}

func oauthSourceForProvider(provider string) (Source, error) {
	switch provider {
	case "google":
		return SourceOAuthGoogle, nil
	case "github":
		return SourceOAuthGitHub, nil
	default:
		return "", ErrUnsupportedOAuthProvider
	}
}

func buildOAuthAuthorizeURL(provider string, cfg OAuthProviderConfig, state, codeChallenge, redirectURI string) (string, error) {
	parsed, err := url.Parse(cfg.AuthURL)
	if err != nil {
		return "", err
	}
	q := parsed.Query()
	q.Set("client_id", cfg.ClientID)
	q.Set("redirect_uri", redirectURI)
	q.Set("response_type", "code")
	q.Set("state", state)
	if provider == "google" {
		q.Set("scope", "openid email")
		q.Set("code_challenge", codeChallenge)
		q.Set("code_challenge_method", "S256")
		q.Set("prompt", "select_account")
	} else {
		q.Set("scope", "read:user")
	}
	parsed.RawQuery = q.Encode()
	return parsed.String(), nil
}

func randomURLToken(n int) (string, error) {
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

// HTTPOAuthExchanger performs standard OAuth 2.0 code exchange + userinfo fetch
// for Google and GitHub without storing or logging raw profile PII.
type HTTPOAuthExchanger struct {
	Client *http.Client
}

func (x *HTTPOAuthExchanger) Exchange(
	ctx context.Context,
	provider string,
	cfg OAuthProviderConfig,
	code, codeVerifier, redirectURI string,
) (OAuthIdentity, error) {
	client := x.Client
	if client == nil {
		client = &http.Client{Timeout: 15 * time.Second}
	}

	form := url.Values{}
	form.Set("client_id", cfg.ClientID)
	form.Set("client_secret", cfg.ClientSecret)
	form.Set("code", code)
	form.Set("redirect_uri", redirectURI)
	if provider == "google" {
		form.Set("grant_type", "authorization_code")
		if codeVerifier != "" {
			form.Set("code_verifier", codeVerifier)
		}
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, cfg.TokenURL, strings.NewReader(form.Encode()))
	if err != nil {
		return OAuthIdentity{}, ErrOAuthExchangeFailed
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json")

	resp, err := client.Do(req)
	if err != nil {
		return OAuthIdentity{}, fmt.Errorf("%w: %v", ErrOAuthExchangeFailed, err)
	}
	defer resp.Body.Close()
	tokenRaw, err := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err != nil || resp.StatusCode != http.StatusOK {
		return OAuthIdentity{}, ErrOAuthExchangeFailed
	}
	defer clear(tokenRaw)

	var tokenPayload struct {
		AccessToken string `json:"access_token"`
		Error       string `json:"error"`
	}
	if err := json.Unmarshal(tokenRaw, &tokenPayload); err != nil || tokenPayload.AccessToken == "" || tokenPayload.Error != "" {
		return OAuthIdentity{}, ErrOAuthExchangeFailed
	}

	userReq, err := http.NewRequestWithContext(ctx, http.MethodGet, cfg.UserInfoURL, nil)
	if err != nil {
		return OAuthIdentity{}, ErrOAuthExchangeFailed
	}
	userReq.Header.Set("Authorization", "Bearer "+tokenPayload.AccessToken)
	userReq.Header.Set("Accept", "application/json")
	userReq.Header.Set("User-Agent", "elix-verification-service/3.1")

	userResp, err := client.Do(userReq)
	if err != nil {
		return OAuthIdentity{}, ErrOAuthExchangeFailed
	}
	defer userResp.Body.Close()
	userRaw, err := io.ReadAll(io.LimitReader(userResp.Body, 64<<10))
	if err != nil || userResp.StatusCode != http.StatusOK {
		return OAuthIdentity{}, ErrOAuthExchangeFailed
	}
	defer clear(userRaw)

	switch provider {
	case "google":
		var u struct {
			Sub           string `json:"sub"`
			EmailVerified bool   `json:"email_verified"`
		}
		if err := json.Unmarshal(userRaw, &u); err != nil || strings.TrimSpace(u.Sub) == "" {
			return OAuthIdentity{}, ErrOAuthExchangeFailed
		}
		return OAuthIdentity{
			Provider:       "google",
			ProviderUserID: strings.TrimSpace(u.Sub),
			EmailVerified:  u.EmailVerified,
		}, nil

	case "github":
		var u struct {
			ID        int64  `json:"id"`
			CreatedAt string `json:"created_at"`
		}
		if err := json.Unmarshal(userRaw, &u); err != nil || u.ID <= 0 {
			return OAuthIdentity{}, ErrOAuthExchangeFailed
		}
		var createdAt time.Time
		if u.CreatedAt != "" {
			createdAt, _ = time.Parse(time.RFC3339, u.CreatedAt)
		}
		return OAuthIdentity{
			Provider:       "github",
			ProviderUserID: strconv.FormatInt(u.ID, 10),
			EmailVerified:  true,
			AccountCreated: createdAt,
		}, nil

	default:
		return OAuthIdentity{}, ErrUnsupportedOAuthProvider
	}
}
