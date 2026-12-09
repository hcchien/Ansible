package nullifier

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// PostgresStore persists verified_nullifiers inside the isolated Issuer DB.
type PostgresStore struct {
	pool *pgxpool.Pool
}

func NewPostgresStore(pool *pgxpool.Pool) *PostgresStore {
	return &PostgresStore{pool: pool}
}

func (s *PostgresStore) FindByAnyHash(ctx context.Context, hashes []string) (*Binding, error) {
	if len(hashes) == 0 {
		return nil, nil
	}
	const q = `
		SELECT nullifier_hash, source, tier, account_id, bound_at, cooldown_until,
		       status, COALESCE(previous_account_id, ''), updated_at
		FROM verified_nullifiers
		WHERE nullifier_hash = ANY($1)
		LIMIT 1`
	var b Binding
	var sourceStr, statusStr string
	err := s.pool.QueryRow(ctx, q, hashes).Scan(
		&b.NullifierHash,
		&sourceStr,
		&b.Tier,
		&b.AccountID,
		&b.BoundAt,
		&b.CooldownUntil,
		&statusStr,
		&b.PreviousAccountID,
		&b.UpdatedAt,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	b.Source = Source(sourceStr)
	b.Status = Status(statusStr)
	return &b, nil
}

func (s *PostgresStore) UpsertBinding(ctx context.Context, b Binding) error {
	const q = `
		INSERT INTO verified_nullifiers (
			nullifier_hash, source, tier, account_id, bound_at, cooldown_until,
			status, previous_account_id, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, NULLIF($8, ''), $9)
		ON CONFLICT (nullifier_hash) DO UPDATE SET
			source              = EXCLUDED.source,
			tier                = EXCLUDED.tier,
			account_id          = EXCLUDED.account_id,
			bound_at            = EXCLUDED.bound_at,
			cooldown_until      = EXCLUDED.cooldown_until,
			status              = EXCLUDED.status,
			previous_account_id = EXCLUDED.previous_account_id,
			updated_at          = EXCLUDED.updated_at`
	_, err := s.pool.Exec(ctx, q,
		b.NullifierHash,
		string(b.Source),
		b.Tier,
		b.AccountID,
		b.BoundAt,
		b.CooldownUntil,
		string(b.Status),
		b.PreviousAccountID,
		b.UpdatedAt,
	)
	return err
}

func (s *PostgresStore) UpdateStatus(ctx context.Context, hash string, status Status, now time.Time) (*Binding, error) {
	const q = `
		UPDATE verified_nullifiers
		SET status = $2, updated_at = $3
		WHERE nullifier_hash = $1
		RETURNING nullifier_hash, source, tier, account_id, bound_at, cooldown_until,
		          status, COALESCE(previous_account_id, ''), updated_at`
	var b Binding
	var sourceStr, statusStr string
	err := s.pool.QueryRow(ctx, q, hash, string(status), now).Scan(
		&b.NullifierHash,
		&sourceStr,
		&b.Tier,
		&b.AccountID,
		&b.BoundAt,
		&b.CooldownUntil,
		&statusStr,
		&b.PreviousAccountID,
		&b.UpdatedAt,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	b.Source = Source(sourceStr)
	b.Status = Status(statusStr)
	return &b, nil
}
