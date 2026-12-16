package nullifier

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"testing"

	"github.com/trisaura/ansible_issuer/internal/commitment"
)

func TestOAuthEmailCanonicalization(t *testing.T) {
	for input, want := range map[string]string{
		"H.C.Chien+forum@gmail.com":    "hcchien@gmail.com",
		"hc.chien+work@googlemail.com": "hcchien@gmail.com",
		"H.C+work@Example.org":         "H.C+work@example.org",
	} {
		got, err := canonicalOAuthEmail(input)
		if err != nil || got != want {
			t.Fatalf("canonicalization failed: %v", err)
		}
	}
	for _, invalid := range []string{"", "Name <test@example.org>", "bad", "+tag@gmail.com"} {
		if _, err := canonicalOAuthEmail(invalid); err == nil {
			t.Fatal("accepted invalid email")
		}
	}
}

func TestOAuthCrossProviderClaimsAtomicAndPrivate(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryStore()
	engine := NewEngine(commitment.Set{Primary: "test-pepper-v31-primary-secret-key-32bytes"}, store)
	if _, err := engine.bindOAuthIdentity(ctx, SourceOAuthGoogle, "google-1", "account-a", []string{"h.c.chien@gmail.com"}); err != nil {
		t.Fatal(err)
	}
	before := len(store.bindings)
	if _, err := engine.bindOAuthIdentity(ctx, SourceOAuthGitHub, "github-2", "account-b", []string{"new@example.org", "hcchien+alias@gmail.com"}); !errors.Is(err, ErrDuplicateBinding) {
		t.Fatalf("cross-provider duplicate accepted: %v", err)
	}
	if len(store.bindings) != before {
		t.Fatal("failed request left partial reservations")
	}
	if _, err := engine.bindOAuthIdentity(ctx, SourceOAuthGitHub, "github-2", "account-a", []string{"hcchien+alias@gmail.com"}); err != nil {
		t.Fatal(err)
	}
	if _, err := engine.bindOAuthIdentity(ctx, SourceOAuthGoogle, "google-1", "account-b", []string{"changed@example.org"}); !errors.Is(err, ErrDuplicateBinding) {
		t.Fatal("changed email bypassed provider uniqueness")
	}
	for hash, row := range store.bindings {
		if len(hash) != 64 || (row.Source != sourceOAuthEmail && row.Source != SourceOAuthGoogle && row.Source != SourceOAuthGitHub) {
			t.Fatal("unexpected persisted identity data")
		}
	}
	rotated := NewEngine(commitment.Set{Primary: "rotated-pepper-v31-secret-key-32bytes", Previous: []string{"test-pepper-v31-primary-secret-key-32bytes"}}, store)
	if _, err := rotated.bindOAuthIdentity(ctx, SourceOAuthGitHub, "new-subject", "account-b", []string{"hcchien@gmail.com"}); !errors.Is(err, ErrDuplicateBinding) {
		t.Fatal("pepper rotation bypassed duplicate check")
	}
}

func TestOAuthConcurrentCrossProviderClaimsHaveOneWinner(t *testing.T) {
	engine := NewEngine(commitment.Set{Primary: "test-pepper-v31-primary-secret-key-32bytes"}, NewMemoryStore())
	var wins atomic.Int32
	var wg sync.WaitGroup
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			source := SourceOAuthGoogle
			if i%2 == 1 {
				source = SourceOAuthGitHub
			}
			_, err := engine.bindOAuthIdentity(context.Background(), source, fmt.Sprint(i), fmt.Sprint(i), []string{"same+alias@gmail.com"})
			if err == nil {
				wins.Add(1)
			} else if !errors.Is(err, ErrDuplicateBinding) {
				t.Errorf("unexpected error: %v", err)
			}
		}(i)
	}
	wg.Wait()
	if wins.Load() != 1 {
		t.Fatalf("got %d winners", wins.Load())
	}
}
