package nullifier

import (
	"context"
	"net/mail"
	"sort"
	"strings"
)

// This source is an internal reservation, never a qualification or public claim.
const sourceOAuthEmail Source = "oauth_email"

type oauthBindingStore interface {
	BindOAuthClaims(context.Context, []Binding, string) (BindResult, error)
}

func canonicalOAuthEmail(raw string) (string, error) {
	address := strings.TrimSpace(raw)
	parsed, err := mail.ParseAddress(address)
	if err != nil || parsed.Address != address || len(address) > 254 {
		return "", ErrOAuthEmailNotVerified
	}
	i := strings.LastIndex(address, "@")
	if i <= 0 {
		return "", ErrOAuthEmailNotVerified
	}
	local, domain := address[:i], strings.ToLower(address[i+1:])
	if domain == "gmail.com" || domain == "googlemail.com" {
		domain = "gmail.com"
		local = strings.ToLower(strings.SplitN(local, "+", 2)[0])
		local = strings.ReplaceAll(local, ".", "")
	}
	if local == "" {
		return "", ErrOAuthEmailNotVerified
	}
	return local + "@" + domain, nil
}

func (e *Engine) bindOAuthIdentity(ctx context.Context, source Source, subject, account string, emails []string) (BindResult, error) {
	store, ok := e.store.(oauthBindingStore)
	if !ok {
		return BindResult{}, ErrOAuthProviderUnconfigured
	}
	if subject == "" || account == "" || len(emails) == 0 || len(emails) > 500 {
		return BindResult{}, ErrOAuthEmailNotVerified
	}
	now := e.now()
	claims := map[string]Binding{}
	add := func(source Source, value string) string {
		hashes := e.ComputeAllNullifiers(source, value)
		for _, hash := range hashes {
			claims[hash] = Binding{NullifierHash: hash, Source: source, Tier: TierLv1AntiBot,
				AccountID: account, BoundAt: now, CooldownUntil: now.Add(DefaultLv1TransferCooldown),
				Status: StatusActive, UpdatedAt: now}
		}
		return hashes[0]
	}
	primary := add(source, subject)
	for _, email := range emails {
		canonical, err := canonicalOAuthEmail(email)
		if err != nil {
			return BindResult{}, err
		}
		add(sourceOAuthEmail, canonical)
	}
	rows := make([]Binding, 0, len(claims))
	for _, row := range claims {
		rows = append(rows, row)
	}
	// Consistent row-lock order prevents deadlocks for overlapping email sets.
	sort.Slice(rows, func(i, j int) bool { return rows[i].NullifierHash < rows[j].NullifierHash })
	return store.BindOAuthClaims(ctx, rows, primary)
}

func oauthBindingConflict(existing, proposed Binding) error {
	if existing.Status != StatusActive {
		return ErrBindingSuspended
	}
	if existing.AccountID != proposed.AccountID || existing.Source != proposed.Source {
		return ErrDuplicateBinding
	}
	return nil
}

func (s *MemoryStore) BindOAuthClaims(_ context.Context, rows []Binding, primary string) (BindResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	_, already := s.bindings[primary]
	for _, row := range rows {
		if current, ok := s.bindings[row.NullifierHash]; ok {
			if err := oauthBindingConflict(current, row); err != nil {
				return BindResult{}, err
			}
		}
	}
	for _, row := range rows {
		if _, ok := s.bindings[row.NullifierHash]; !ok {
			s.bindings[row.NullifierHash] = row
		}
	}
	b := s.bindings[primary]
	return BindResult{Binding: b, AlreadyBound: already, CooldownUntil: b.CooldownUntil}, nil
}

func (s *PostgresStore) BindOAuthClaims(ctx context.Context, rows []Binding, primary string) (BindResult, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return BindResult{}, err
	}
	defer tx.Rollback(ctx)
	var result BindResult
	for _, row := range rows {
		tag, err := tx.Exec(ctx, `INSERT INTO verified_nullifiers
		(nullifier_hash,source,tier,account_id,bound_at,cooldown_until,status,updated_at)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT (nullifier_hash) DO NOTHING`,
			row.NullifierHash, string(row.Source), row.Tier, row.AccountID, row.BoundAt,
			row.CooldownUntil, string(row.Status), row.UpdatedAt)
		if err != nil {
			return BindResult{}, err
		}
		var current Binding
		err = tx.QueryRow(ctx, `SELECT nullifier_hash,source,tier,account_id,bound_at,
		cooldown_until,status,updated_at FROM verified_nullifiers WHERE nullifier_hash=$1 FOR UPDATE`,
			row.NullifierHash).Scan(&current.NullifierHash, &current.Source, &current.Tier,
			&current.AccountID, &current.BoundAt, &current.CooldownUntil, &current.Status, &current.UpdatedAt)
		if err != nil {
			return BindResult{}, err
		}
		if err := oauthBindingConflict(current, row); err != nil {
			return BindResult{}, err
		}
		if row.NullifierHash == primary {
			result = BindResult{Binding: current, AlreadyBound: tag.RowsAffected() == 0, CooldownUntil: current.CooldownUntil}
		}
	}
	if err := tx.Commit(ctx); err != nil {
		return BindResult{}, err
	}
	return result, nil
}
