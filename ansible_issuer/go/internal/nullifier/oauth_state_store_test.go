package nullifier

import (
	"context"
	"errors"
	"net/url"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/trisaura/ansible_issuer/internal/commitment"
)

func TestOAuthSharedStateAcrossInstancesAndBindings(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryOAuthStateStore()
	engine := NewEngine(commitment.Set{Primary: "test-pepper-v31-primary-secret-key-32bytes"}, NewMemoryStore())
	newService := func() *OAuthService { return NewOAuthService(engine, nil, nil, true).WithStateStore(store) }
	for _, provider := range []string{"google", "github"} {
		a, b := newService(), newService()
		if _, err := a.Start(ctx, provider, "a", "https://evil.test/oauth/callback"); err == nil {
			t.Fatal("accepted unapproved redirect")
		}
		st, err := a.Start(ctx, provider, "a", "https://elix.cool/oauth/callback")
		if err != nil {
			t.Fatal(err)
		}
		u, _ := url.Parse(st.AuthorizeURL)
		if u.Query().Get("code_challenge_method") != "S256" || u.Query().Get("code_challenge") == "" {
			t.Fatal("missing PKCE")
		}
		if _, err := b.Complete(ctx, provider, "wrong-account", "code", st.State, "", false); !errors.Is(err, ErrOAuthStateInvalid) {
			t.Fatal("accepted different account")
		}
		if _, err := b.Complete(ctx, provider, "a", "code-"+provider, st.State, "", false); err != nil {
			t.Fatal(err)
		}
		if _, err := a.Complete(ctx, provider, "a", "code", st.State, "", false); !errors.Is(err, ErrOAuthStateInvalid) {
			t.Fatal("accepted replay")
		}
	}
}

func TestOAuthStateConsumedAtomicallyAndExpiresAtBoundary(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryOAuthStateStore()
	now := time.Now().UTC()
	rec := oauthStateRecord{Provider: "google", AccountID: "a", ExpiresAt: now.Add(time.Minute)}
	if err := store.Put(ctx, "state", rec, now); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Consume(ctx, "state", "github", "a", now); !errors.Is(err, ErrOAuthStateInvalid) {
		t.Fatal("provider mismatch accepted")
	}
	var wins atomic.Int32
	var wg sync.WaitGroup
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := store.Consume(ctx, "state", "google", "a", now); err == nil {
				wins.Add(1)
			}
		}()
	}
	wg.Wait()
	if wins.Load() != 1 {
		t.Fatal("state consumed more than once")
	}
	if err := store.Put(ctx, "expired", rec, now); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Consume(ctx, "expired", "google", "a", rec.ExpiresAt); !errors.Is(err, ErrOAuthStateExpired) {
		t.Fatal("expiry boundary accepted")
	}
}
