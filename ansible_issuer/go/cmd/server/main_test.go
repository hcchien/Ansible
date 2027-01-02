package main

import (
	"context"
	"errors"
	"path/filepath"
	"strings"
	"testing"

	"github.com/trisaura/ansible_issuer/internal/vc"
)

func TestIsProdLikeEnvironment(t *testing.T) {
	cases := []struct {
		name      string
		kService  string
		issuerURL string
		want      bool
	}{
		{"cloud run marker set", "ansible-issuer", "http://localhost:4002", true},
		{"local http", "", "http://localhost:4002", false},
		{"loopback https", "", "https://127.0.0.1:4002", false},
		{"dotlocalhost https", "", "https://issuer.localhost", false},
		{"private range https", "", "https://10.0.0.5", false},
		{"public https url", "", "https://issuer.trisaura.example", true},
		{"empty issuer url", "", "", false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("K_SERVICE", tc.kService)
			if got := isProdLikeEnvironment(tc.issuerURL); got != tc.want {
				t.Fatalf("isProdLikeEnvironment(%q) with K_SERVICE=%q = %v, want %v", tc.issuerURL, tc.kService, got, tc.want)
			}
		})
	}
}

func TestBuildCredentialStoreRequiresDurablePathOutsideMockMode(t *testing.T) {
	_, err := buildCredentialStoreFromEnv(false, nil)
	if !errors.Is(err, errPersonhoodBindingStoreConfigMissing) {
		t.Fatalf("expected missing durable binding store path error, got %v", err)
	}
}

func TestBuildCredentialStoreBuildsFileStoreWhenConfigured(t *testing.T) {
	t.Setenv("PERSONHOOD_BINDING_STORE_PATH", filepath.Join(t.TempDir(), "personhood-bindings.json"))

	store, err := buildCredentialStoreFromEnv(false, nil)
	if err != nil {
		t.Fatalf("build credential store: %v", err)
	}
	if store == nil {
		t.Fatal("expected credential store")
	}
	if err := store.CheckDuplicate("unbound-commitment"); err != nil {
		t.Fatalf("unexpected duplicate from empty durable store: %v", err)
	}
}

func TestValidateCommitmentPepper(t *testing.T) {
	strong := "0123456789abcdef0123456789abcdef" // 32 bytes, no sentinel
	cases := []struct {
		name    string
		pepper  string
		wantErr bool
	}{
		{"strong 32-byte pepper", strong, false},
		{"too short", "short-pepper", true},
		{"dev sentinel full", "dev-pepper-not-for-production-000000000000", true},
		{"dev- prefix sentinel", "dev-abcdefghijklmnopqrstuvwxyz0123", true},
		{"changeme sentinel", "changeme-changeme-changeme-changeme", true},
		{"placeholder sentinel", "placeholder-placeholder-placeholder", true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			err := validateCommitmentPepper(tc.pepper)
			if tc.wantErr && err == nil {
				t.Fatalf("expected error for %q, got nil", tc.pepper)
			}
			if !tc.wantErr && err != nil {
				t.Fatalf("unexpected error for %q: %v", tc.pepper, err)
			}
		})
	}
}

func TestValidateIssuerPrivateKeyHex(t *testing.T) {
	realKey := "61357fa541863df68f248a8c79244bf6652d96c1a43b42624c3f00988fd2d742"
	cases := []struct {
		name    string
		key     string
		wantErr bool
	}{
		{"valid 64-hex key", realKey, false},
		{"wrong length", "abcd", true},
		{"non-hex", "zz61b19deffe6a5f43e1a3b0e3f4c9b2a7d81f6e0c5b4a3928176554433221100", true},
		{"all zero", "0000000000000000000000000000000000000000000000000000000000000000", true},
		{"all ones (ff)", "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", true},
		{"repeated nibble", "1111111111111111111111111111111111111111111111111111111111111111", true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			err := validateIssuerPrivateKeyHex(tc.key)
			if tc.wantErr && err == nil {
				t.Fatalf("expected error for %q, got nil", tc.key)
			}
			if !tc.wantErr && err != nil {
				t.Fatalf("unexpected error for %q: %v", tc.key, err)
			}
		})
	}
}

func TestProductionIssuerSignerRequiresKMSAndForbidsRawSeed(t *testing.T) {
	t.Setenv("ANSIBLE_APP_ENV", "prod")
	t.Setenv("K_SERVICE", "")
	t.Setenv("ISSUER_KMS_KEY_VERSION", "")
	validSeed := strings.Repeat("12", 32)

	_, err := buildIssuerSigner(context.Background(), vc.Config{
		IssuerDID: "did:web:issuer.example", PrivKeyHex: validSeed,
	}, false)
	if err == nil || !strings.Contains(err.Error(), "forbidden") {
		t.Fatalf("expected raw seed to be forbidden, got %v", err)
	}

	_, err = buildIssuerSigner(context.Background(), vc.Config{
		IssuerDID: "did:web:issuer.example",
	}, false)
	if err == nil || !strings.Contains(err.Error(), "ISSUER_KMS_KEY_VERSION is required") {
		t.Fatalf("expected KMS requirement, got %v", err)
	}
}

func TestDevelopmentIssuerSignerAllowsExplicitSeed(t *testing.T) {
	t.Setenv("ANSIBLE_APP_ENV", "dev")
	t.Setenv("K_SERVICE", "issuer-dev")
	t.Setenv("ISSUER_KMS_KEY_VERSION", "")
	seed := strings.Repeat("12", 32)
	signer, err := buildIssuerSigner(context.Background(), vc.Config{
		IssuerDID: "did:web:issuer-dev.example", PrivKeyHex: seed,
	}, false)
	if err != nil {
		t.Fatal(err)
	}
	if signer.KeyID() != "did:web:issuer-dev.example#key-1" {
		t.Fatalf("unexpected key id %q", signer.KeyID())
	}
}
