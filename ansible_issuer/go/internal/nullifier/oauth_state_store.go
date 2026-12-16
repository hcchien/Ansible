package nullifier

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Stores only a short-lived ceremony and server-generated PKCE verifier, never
// provider tokens, codes, profile data or subjects. Consumption is atomic.
type OAuthStateStore interface {
	Put(context.Context, string, oauthStateRecord, time.Time) error
	Consume(context.Context, string, string, string, time.Time) (oauthStateRecord, error)
}

func oauthStateHash(state string) string {
	sum := sha256.Sum256([]byte(state))
	return hex.EncodeToString(sum[:])
}

type MemoryOAuthStateStore struct {
	mu     sync.Mutex
	states map[string]oauthStateRecord
}

func NewMemoryOAuthStateStore() *MemoryOAuthStateStore {
	return &MemoryOAuthStateStore{states: make(map[string]oauthStateRecord)}
}

func (s *MemoryOAuthStateStore) Put(_ context.Context, state string, rec oauthStateRecord, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	for key, item := range s.states {
		if !now.Before(item.ExpiresAt) {
			delete(s.states, key)
		}
	}
	key := oauthStateHash(state)
	if _, ok := s.states[key]; ok {
		return ErrOAuthStateInvalid
	}
	s.states[key] = rec
	return nil
}

func (s *MemoryOAuthStateStore) Consume(_ context.Context, state, provider, account string, now time.Time) (oauthStateRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	key := oauthStateHash(state)
	rec, ok := s.states[key]
	if !ok || rec.Provider != provider || rec.AccountID != account {
		return oauthStateRecord{}, ErrOAuthStateInvalid
	}
	delete(s.states, key)
	if !now.Before(rec.ExpiresAt) {
		return oauthStateRecord{}, ErrOAuthStateExpired
	}
	return rec, nil
}

type PostgresOAuthStateStore struct{ pool *pgxpool.Pool }

func NewPostgresOAuthStateStore(pool *pgxpool.Pool) *PostgresOAuthStateStore {
	return &PostgresOAuthStateStore{pool: pool}
}

func (s *PostgresOAuthStateStore) Put(ctx context.Context, state string, rec oauthStateRecord, now time.Time) error {
	if _, err := s.pool.Exec(ctx, `DELETE FROM oauth_verification_states WHERE expires_at <= $1`, now); err != nil {
		return err
	}
	_, err := s.pool.Exec(ctx, `INSERT INTO oauth_verification_states
  (state_hash, provider, account_id, redirect_uri, code_verifier, expires_at)
  VALUES ($1,$2,$3,$4,$5,$6)`, oauthStateHash(state), rec.Provider, rec.AccountID, rec.RedirectURI, rec.CodeVerifier, rec.ExpiresAt)
	return err
}

func (s *PostgresOAuthStateStore) Consume(ctx context.Context, state, provider, account string, now time.Time) (oauthStateRecord, error) {
	var rec oauthStateRecord
	err := s.pool.QueryRow(ctx, `DELETE FROM oauth_verification_states
  WHERE state_hash=$1 AND provider=$2 AND account_id=$3
  RETURNING provider,account_id,redirect_uri,code_verifier,expires_at`,
		oauthStateHash(state), provider, account).Scan(&rec.Provider, &rec.AccountID, &rec.RedirectURI, &rec.CodeVerifier, &rec.ExpiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return oauthStateRecord{}, ErrOAuthStateInvalid
	}
	if err != nil {
		return oauthStateRecord{}, err
	}
	if !now.Before(rec.ExpiresAt) {
		return oauthStateRecord{}, ErrOAuthStateExpired
	}
	return rec, nil
}
