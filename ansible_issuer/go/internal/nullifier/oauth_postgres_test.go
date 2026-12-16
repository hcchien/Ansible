package nullifier

import (
	"context"
	"errors"
	"fmt"
	"os"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/trisaura/ansible_issuer/internal/commitment"
	"github.com/trisaura/ansible_issuer/internal/pgstore"
)

func TestOAuthPostgresConcurrentClaimsAndState(t *testing.T) {
	dsn := os.Getenv("ISSUER_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("ISSUER_TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgstore.Connect(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := pgstore.EnsureSchema(ctx, pool); err != nil {
		t.Fatal(err)
	}
	prefix := fmt.Sprintf("oauth-test-%d", time.Now().UnixNano())
	defer pool.Exec(ctx, "DELETE FROM verified_nullifiers WHERE account_id LIKE $1", prefix+"%")
	engine := NewEngine(commitment.Set{Primary: prefix}, NewPostgresStore(pool))
	var wins atomic.Int32
	var wg sync.WaitGroup
	for i := 0; i < 12; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			source := SourceOAuthGoogle
			if i%2 == 1 {
				source = SourceOAuthGitHub
			}
			_, err := engine.bindOAuthIdentity(ctx, source, fmt.Sprint(i), fmt.Sprintf("%s-%d", prefix, i), []string{"shared@gmail.com", "shared+tag@gmail.com"})
			if err == nil {
				wins.Add(1)
			} else if !errors.Is(err, ErrDuplicateBinding) {
				t.Errorf("concurrent bind: %v", err)
			}
		}(i)
	}
	wg.Wait()
	if wins.Load() != 1 {
		t.Fatalf("got %d successful transactions", wins.Load())
	}
	var count int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM verified_nullifiers WHERE account_id LIKE $1", prefix+"%").Scan(&count); err != nil {
		t.Fatal(err)
	}
	if count != 2 {
		t.Fatalf("partial reservations remain: %d", count)
	}
	stateStore := NewPostgresOAuthStateStore(pool)
	now := time.Now().UTC()
	if err := stateStore.Put(ctx, prefix, oauthStateRecord{Provider: "google", AccountID: prefix, RedirectURI: "https://elix.cool/oauth/callback", CodeVerifier: "pkce", ExpiresAt: now.Add(time.Minute)}, now); err != nil {
		t.Fatal(err)
	}
	if _, err := stateStore.Consume(ctx, prefix, "github", prefix, now); !errors.Is(err, ErrOAuthStateInvalid) {
		t.Fatal("provider mismatch accepted")
	}
	wins.Store(0)
	for i := 0; i < 12; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, err := NewPostgresOAuthStateStore(pool).Consume(ctx, prefix, "google", prefix, now); err == nil {
				wins.Add(1)
			} else if !errors.Is(err, ErrOAuthStateInvalid) {
				t.Errorf("consume: %v", err)
			}
		}()
	}
	wg.Wait()
	if wins.Load() != 1 {
		t.Fatal("state consumed more than once")
	}
}
