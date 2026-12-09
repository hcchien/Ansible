package vc_test

import (
	"strings"
	"testing"

	"github.com/trisaura/ansible_issuer/internal/vc"
)

func TestDemoMembershipIsReusableAndScopedToDevelopment(t *testing.T) {
	iss, err := vc.NewIssuer(vc.Config{IssuerDID: "did:web:issuer-dev.elix.cool", IssuerURL: "https://issuer-dev.elix.cool", PrivKeyHex: strings.Repeat("38", 32)}, vc.NewStore())
	if err != nil {
		t.Fatal(err)
	}
	card, err := iss.DemoMembership()
	if err != nil || !iss.VerifyProof(card) {
		t.Fatalf("invalid sample credential: %v", err)
	}
	if subject := card["credentialSubject"].(map[string]any); len(subject) != 1 || subject["id"] != "did:example:community-garden-guest" {
		t.Fatal("unexpected sample claims", subject)
	}
	next, err := iss.DemoMembership()
	if err != nil || next["id"] != card["id"] {
		t.Fatalf("sample changed on retry: %v", err)
	}
	if _, err := newTestIssuer(t).DemoMembership(); err == nil {
		t.Fatal("production accepted sample issuance")
	}
}
