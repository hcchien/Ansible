package trustedchain

import (
	"context"
	"time"

	"github.com/trisaura/ansible_issuer/internal/nullifier"
)

// Sourced only from the isolated, verified directory. Root must be the
// canonical cross-source subject, never inferred from a per-source hash.
type evidence struct {
	Account, Hash string
	ValidUntil    time.Time
	CrossSource   bool
}

func qualify(ctx context.Context, store nullifier.Store, p principal, v evidence, now time.Time) principal {
	return qualifyBinding(ctx, store, p, v, now, v.CrossSource)
}
func qualifyBinding(ctx context.Context, store nullifier.Store, p principal, v evidence, now time.Time, eligible bool) principal {
	unknown := func() principal { p.Level = "unknown"; p.Root = ""; return p }
	if p.Level != "lv2" {
		return p
	}
	if store == nil || !eligible || !p.strong() || v.Account == "" || v.Hash == "" || v.ValidUntil.IsZero() {
		return unknown()
	}
	b, err := store.FindByAnyHash(ctx, []string{v.Hash})
	if err != nil || b == nil || b.NullifierHash != v.Hash || b.Tier != nullifier.TierLv2Document || string(b.Source) != p.Source || b.BoundAt.IsZero() || b.BoundAt.After(now) {
		return unknown()
	}
	switch {
	case b.AccountID != v.Account:
		p.Level = "transferred"
	case b.Status == nullifier.StatusRevoked:
		p.Level = "revoked"
	case b.Status == nullifier.StatusSuspended:
		p.Level = "suspended"
	case b.Status != nullifier.StatusActive:
		return unknown()
	case !now.Before(v.ValidUntil):
		p.Level = "expired"
		p.expiredAt = v.ValidUntil.Unix()
	}
	return p
}

// Bind all lookups, including both witnesses at final confirmation, to this
// request's context. Never replace the shared engine's lookup concurrently.
type directory struct {
	store    nullifier.Store
	evidence func(context.Context, string) evidence
}

func (d directory) scoped(ctx context.Context, e *engine) *engine {
	scoped := *e
	scoped.lookup = func(key string) principal {
		p := e.lookup(key)
		if p.Level != "lv2" {
			return p
		}
		var v evidence
		if d.evidence != nil {
			v = d.evidence(ctx, key)
		}
		return qualify(ctx, d.store, p, v, e.clock())
	}
	return &scoped
}
