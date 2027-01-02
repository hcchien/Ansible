package main

import (
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/trisaura/ansible_issuer/internal/api"
	"github.com/trisaura/ansible_issuer/internal/commitment"
	"github.com/trisaura/ansible_issuer/internal/hostedapi"
	"github.com/trisaura/ansible_issuer/internal/hostedissuer"
	"github.com/trisaura/ansible_issuer/internal/nullifier"
	"github.com/trisaura/ansible_issuer/internal/oid4vci"

	"github.com/trisaura/ansible_issuer/internal/pgstore"
	"github.com/trisaura/ansible_issuer/internal/trustedchain"
	"github.com/trisaura/ansible_issuer/internal/vc"
)

func main() {
	cfg := vc.Config{
		IssuerDID:  mustEnv("ISSUER_DID"),
		IssuerURL:  mustEnv("ISSUER_URL"),
		PrivKeyHex: os.Getenv("ISSUER_PRIVATE_KEY_HEX"),
		TTLDays:    envInt("VC_TTL_DAYS", 90),
	}
	pepper := mustEnv("SUBJECT_COMMITMENT_PEPPER")
	previousPeppers := splitCSV(os.Getenv("SUBJECT_COMMITMENT_PEPPER_PREVIOUS"))
	mockMode := os.Getenv("MOCK_MODE") == "true"
	if mockMode && isProdLikeEnvironment(cfg.IssuerURL) {
		log.Fatal("MOCK_MODE=true refused: production requires durable verification state and real providers. Unset MOCK_MODE.")

	}

	// Reject weak/known secrets at boot outside dev. A dev-sentinel pepper or a
	// placeholder private key would silently make commitments/proofs forgeable,
	// so fail closed rather than start. Skipped under MOCK_MODE (dev only).
	if !mockMode {
		if err := validateCommitmentPepper(pepper); err != nil {
			log.Fatalf("SUBJECT_COMMITMENT_PEPPER rejected: %v", err)
		}
		for _, prev := range previousPeppers {
			if err := validateCommitmentPepper(prev); err != nil {
				log.Fatalf("SUBJECT_COMMITMENT_PEPPER_PREVIOUS entry rejected: %v", err)
			}
		}
	}
	peppers := commitment.NewSet(pepper, previousPeppers)
	port := os.Getenv("PORT")
	if port == "" {
		port = "4002"
	}

	// One shared connection pool for all durable issuer stores (legacy status +
	// account bindings) when a database is configured outside mock mode.
	var pgPool *pgxpool.Pool
	if databaseURL := os.Getenv("DATABASE_URL"); !mockMode && databaseURL != "" {
		pool, err := pgstore.Connect(context.Background(), databaseURL)
		if err != nil {
			log.Fatal(err)
		}
		if err := pgstore.EnsureSchema(context.Background(), pool); err != nil {
			log.Fatal(err)
		}
		defer pool.Close()
		pgPool = pool
		log.Println("issuer durable stores: PostgreSQL")
	}

	store, err := buildCredentialStoreFromEnv(mockMode, pgPool)
	if err != nil {
		log.Fatal(err)
	}
	signer, err := buildIssuerSigner(context.Background(), cfg, mockMode)
	if err != nil {
		log.Fatalf("issuer signer init: %v", err)
	}
	issuer, err := vc.NewIssuerWithSigner(cfg, store, signer)
	if err != nil {
		log.Fatalf("issuer init: %v", err)
	}

	mux := http.NewServeMux()
	handler := api.NewLifecycleHandler(issuer)
	if adminToken := os.Getenv("ISSUER_ADMIN_TOKEN"); adminToken != "" {
		handler.ConfigureAdmin(adminToken)
		log.Println("credential revocation endpoint enabled (bearer-token guarded)")
	} else {
		log.Println("credential revocation endpoint disabled: set ISSUER_ADMIN_TOKEN to enable")
	}
	handler.RegisterLifecycle(mux)
	// No platform has completed device acceptance yet. Keep this separate from mock providers.
	community, private, err := configureTrustedChain(pgPool, mockMode)
	if err != nil {
		if os.Getenv("ELIX_CV_PROVISION") == "true" {
			log.Fatal("community verification provisioning failed")
		}
		log.Print("community verification unavailable, exchange closed")
	}
	if private != nil {
		defer private.Close()
	}
	if pg, ok := store.(*vc.PostgresStore); ok && community != nil {
		pg.OnPassportRevoked = community.RevokeHumanity
	}
	trustedchain.Register(mux, community)
	registerTrustedChainConsensus(mux, community)
	configureHostedIssuer(mux, pgPool)
	configureV3VerificationEngine(mux, peppers, pgPool, mockMode)

	// Bound every phase of a connection's lifetime so a slow or idle client
	// cannot pin a connection (slowloris). ReadHeaderTimeout is the key
	// slowloris guard; the rest cap total request/response and idle time.
	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           mux,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	// On Cloud Run the platform sends SIGTERM before stopping the instance.
	// Drain in-flight requests so a revocation whose durable store write is in
	// progress completes before exit, rather than being cut off by SIGKILL.
	idleClosed := make(chan struct{})
	go func() {
		sigCh := make(chan os.Signal, 1)
		signal.Notify(sigCh, syscall.SIGTERM, syscall.SIGINT)
		<-sigCh
		log.Println("shutdown signal received, draining connections")
		ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
		defer cancel()
		if err := srv.Shutdown(ctx); err != nil {
			log.Printf("graceful shutdown error: %v", err)
		}
		close(idleClosed)
	}()

	log.Printf("ansible_issuer (go) listening on :%s", port)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
	<-idleClosed
}

func configureHostedIssuer(mux *http.ServeMux, pool *pgxpool.Pool) {
	enabled := os.Getenv("HOSTED_ISSUER_ENABLED") == "true"
	if !enabled {
		if isProductionEnvironment() {
			log.Fatal("HOSTED_ISSUER_ENABLED=true is required in production")
		}
		log.Println("hosted issuer control plane disabled")
		return
	}
	if pool == nil {
		log.Fatal("hosted issuer requires DATABASE_URL")
	}
	rpID := mustEnv("ISSUER_WEBAUTHN_RP_ID")
	origins := splitCSV(mustEnv("ISSUER_WEBAUTHN_ORIGINS"))
	store := hostedissuer.NewPostgresStore(pool)
	capabilities := hostedissuer.NewAdminCapabilityService(store, time.Now)
	webauthnService, err := hostedissuer.NewAdminWebAuthnService(rpID, origins, store, capabilities, time.Now)
	if err != nil {
		log.Fatalf("hosted issuer WebAuthn init: %v", err)
	}
	control := hostedissuer.NewControlPlane(store, time.Now)
	governance := hostedissuer.NewGovernance(store, time.Now)
	kmsClient := vc.NewGCPKMSRESTClient(nil)
	keys := hostedissuer.NewKeyManager(store, kmsClient, time.Now)
	hostedapi.NewHandler(store, control, governance, webauthnService, capabilities, keys, time.Now).Register(mux)
	oidState := oid4vci.NewStateService(oid4vci.NewPostgresStateStore(pool), time.Now)
	oidIssuer := oid4vci.NewIssuer(oidState, store, keys, strings.TrimSuffix(mustEnv("ISSUER_URL"), "/"), time.Now)
	oid4vci.NewHandler(oidIssuer, capabilities, governance).RegisterLifecycle(mux)
	log.Printf("hosted issuer control plane enabled (WebAuthn RP %s)", rpID)
}

// buildIssuerSigner makes raw seed custody an explicit local-development
// exception. Production must use a versioned, non-exportable Cloud KMS key and
// fails closed if the old secret is still configured, preventing accidental
// dual custody. Cloud KMS does not offer EC_SIGN_ED25519 with HSM protection;
// its software-protected KMS key is still non-exportable and preserves the
// Ed25519 Data Integrity suite used by issued credentials.
func buildIssuerSigner(ctx context.Context, cfg vc.Config, mockMode bool) (vc.Signer, error) {
	keyVersion := strings.TrimSpace(os.Getenv("ISSUER_KMS_KEY_VERSION"))
	production := isProductionEnvironment()
	if production && cfg.PrivKeyHex != "" {
		return nil, errors.New("ISSUER_PRIVATE_KEY_HEX is forbidden in production; remove it and configure ISSUER_KMS_KEY_VERSION")
	}
	if production && keyVersion == "" {
		return nil, errors.New("ISSUER_KMS_KEY_VERSION is required in production")
	}
	if keyVersion != "" {
		return vc.NewGCPKMSEd25519Signer(ctx, keyVersion, vc.NewGCPKMSRESTClient(nil), false)
	}
	if !mockMode && cfg.PrivKeyHex == "" {
		return nil, errors.New("configure ISSUER_KMS_KEY_VERSION, or ISSUER_PRIVATE_KEY_HEX for non-production development only")
	}
	if err := validateIssuerPrivateKeyHex(cfg.PrivKeyHex); err != nil {
		return nil, fmt.Errorf("ISSUER_PRIVATE_KEY_HEX rejected: %w", err)
	}
	return vc.NewEd25519SeedSigner(cfg.IssuerDID+"#key-1", cfg.PrivKeyHex)
}

func isProductionEnvironment() bool {
	for _, key := range []string{"ANSIBLE_APP_ENV", "APP_ENV", "ENVIRONMENT"} {
		switch strings.ToLower(strings.TrimSpace(os.Getenv(key))) {
		case "prod", "production":
			return true
		}
	}
	service := strings.ToLower(os.Getenv("K_SERVICE"))
	return strings.HasSuffix(service, "-prod") || service == "issuer-prod" || service == "ansible-issuer-prod"
}

// isProdLikeEnvironment reports whether the process appears to be running in a
// managed/production deployment, in which case MOCK_MODE must be refused. Two
// signals are used: Cloud Run injects K_SERVICE into every container, and a
// production issuer is served from a non-local HTTPS ISSUER_URL. Staging on
// Cloud Run uses the `contract` adapter (not mock mode), so K_SERVICE being set
// is a sufficient guard there too.
func isProdLikeEnvironment(issuerURL string) bool {
	if os.Getenv("K_SERVICE") != "" {
		return true
	}
	u, err := url.Parse(issuerURL)
	if err != nil || u.Scheme != "https" {
		return false
	}
	host := u.Hostname()
	if host == "" || host == "localhost" || strings.HasSuffix(host, ".localhost") {
		return false
	}
	if ip := net.ParseIP(host); ip != nil {
		if ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() {
			return false
		}
	}
	return true
}

func mustEnv(key string) string {
	v := os.Getenv(key)
	if v == "" {
		log.Fatalf("required env var %s is not set", key)
	}
	return v
}

// devSecretSentinels are substrings that mark a value as a development
// placeholder that must never reach production.
var devSecretSentinels = []string{
	"dev-pepper-not-for-production",
	"dev-",
	"changeme",
	"placeholder",
	"example",
	"test-pepper",
}

// minPepperBytes is the minimum accepted pepper length. HMAC-SHA256 keys shorter
// than the block-relevant 32 bytes materially reduce brute-force cost, and a
// short pepper is a strong sign of a hand-typed dev value.
const minPepperBytes = 32

// validateCommitmentPepper rejects a commitment pepper that is too short or
// matches a known dev sentinel, since either makes subject commitments (and thus
// the one-person-one-credential guarantee) forgeable.
func validateCommitmentPepper(pepper string) error {
	if len(pepper) < minPepperBytes {
		return fmt.Errorf("pepper must be at least %d bytes, got %d", minPepperBytes, len(pepper))
	}
	lower := strings.ToLower(pepper)
	for _, s := range devSecretSentinels {
		if strings.Contains(lower, s) {
			return fmt.Errorf("pepper contains dev sentinel %q", s)
		}
	}
	return nil
}

// validateIssuerPrivateKeyHex rejects a signing key that is not a well-formed
// 32-byte Ed25519 seed, or that is an obvious placeholder (all-zero, all-one, or
// a repeated nibble), which would make issued proofs trivially forgeable.
func validateIssuerPrivateKeyHex(keyHex string) error {
	if len(keyHex) != 64 {
		return fmt.Errorf("key must be 64 hex chars (32-byte Ed25519 seed), got %d chars", len(keyHex))
	}
	seed, err := hex.DecodeString(keyHex)
	if err != nil {
		return fmt.Errorf("key is not valid hex: %w", err)
	}
	allZero, allOne := true, true
	for _, b := range seed {
		if b != 0x00 {
			allZero = false
		}
		if b != 0xff {
			allOne = false
		}
	}
	if allZero {
		return errors.New("key is all-zero placeholder")
	}
	if allOne {
		return errors.New("key is all-ones placeholder")
	}
	// A key that is a single repeated hex nibble (e.g. "1111...", "abab...") is
	// almost certainly a hand-typed placeholder, not real key material.
	if isRepeatedNibble(keyHex) {
		return errors.New("key is a repeated-nibble placeholder")
	}
	return nil
}

func isRepeatedNibble(keyHex string) bool {
	if keyHex == "" {
		return false
	}
	first := keyHex[0]
	for i := 1; i < len(keyHex); i++ {
		if keyHex[i] != first {
			return false
		}
	}
	return true
}

func envInt(key string, def int) int {
	if v := os.Getenv(key); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			return n
		}
	}
	return def
}

var errPersonhoodBindingStoreConfigMissing = errors.New("personhood binding store config missing")

func buildCredentialStoreFromEnv(mockMode bool, pool *pgxpool.Pool) (vc.CredentialStore, error) {
	// PostgreSQL when configured so the issuer can scale horizontally;
	// duplicate-prevention is enforced by DB unique constraints across instances.
	if pool != nil {
		log.Println("personhood binding store: PostgreSQL")
		return vc.NewPostgresStore(pool), nil
	}

	storePath := os.Getenv("PERSONHOOD_BINDING_STORE_PATH")
	if storePath == "" {
		if mockMode {
			return vc.NewStore(), nil
		}
		return nil, fmt.Errorf("%w: PERSONHOOD_BINDING_STORE_PATH", errPersonhoodBindingStoreConfigMissing)
	}
	store, err := vc.NewFileStore(storePath)
	if err != nil {
		return nil, fmt.Errorf("personhood binding store init: %w", err)
	}
	return store, nil
}

func configureV3VerificationEngine(
	mux *http.ServeMux,
	peppers commitment.Set,
	pgPool *pgxpool.Pool,

	mockMode bool,
) {
	var store nullifier.Store = nullifier.NewMemoryStore()
	if pgPool != nil {
		store = nullifier.NewPostgresStore(pgPool)
	}
	engine := nullifier.NewEngine(peppers, store)
	carrierPolicy := nullifier.DefaultCarrierPolicy{
		BlockedPrefixes: splitCSV(os.Getenv("SMS_BLOCKED_VOIP_PREFIXES")),
	}
	smsSvc := nullifier.NewSMSService(engine, carrierPolicy, nil, mockMode)

	githubMinAge := 0
	if raw := strings.TrimSpace(os.Getenv("OAUTH_GITHUB_MIN_ACCOUNT_AGE_DAYS")); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil && parsed > 0 {
			githubMinAge = parsed
		}
	}
	oauthSvc := nullifier.NewOAuthService(
		engine,
		map[string]nullifier.OAuthProviderConfig{
			"google": {
				ClientID:     strings.TrimSpace(os.Getenv("OAUTH_GOOGLE_CLIENT_ID")),
				ClientSecret: strings.TrimSpace(os.Getenv("OAUTH_GOOGLE_CLIENT_SECRET")),
			},
			"github": {
				ClientID:          strings.TrimSpace(os.Getenv("OAUTH_GITHUB_CLIENT_ID")),
				ClientSecret:      strings.TrimSpace(os.Getenv("OAUTH_GITHUB_CLIENT_SECRET")),
				MinAccountAgeDays: githubMinAge,
			},
		},
		nil,
		mockMode,
	)

	oauthSvc.WithAllowedRedirectURIs(splitCSV(os.Getenv("OAUTH_ALLOWED_REDIRECT_URIS")))
	if pgPool != nil {
		oauthSvc.WithStateStore(nullifier.NewPostgresOAuthStateStore(pgPool))
	}

	serviceToken := os.Getenv("VERIFICATION_SERVICE_TOKEN")
	if serviceToken == "" && mockMode {
		serviceToken = "dev-verification-service-token"
	}
	adminToken := os.Getenv("ISSUER_ADMIN_TOKEN")
	h := nullifier.NewHandler(engine, smsSvc, serviceToken, adminToken).WithOAuth(oauthSvc)
	h.WithStatusNotifier(nullifier.NewHTTPStatusNotifier(
		os.Getenv("ELIX_CORE_API_URL"), os.Getenv("VERIFICATION_EVENTS_TOKEN")))
	h.Register(mux)
}

func splitCSV(value string) []string {
	if value == "" {
		return nil
	}
	parts := strings.Split(value, ",")
	var result []string
	for _, part := range parts {
		part = strings.TrimSpace(part)
		if part != "" {
			result = append(result, part)
		}
	}
	return result
}
