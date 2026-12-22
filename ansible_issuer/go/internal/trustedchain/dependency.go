package trustedchain

import "context"

// A replacement passport grant cannot conceal revocation of the original.
// Only a natural expiry admits renewal by the same controller and subject
// (verified by sweep). The applicant's own deadline never moves.
func (e *engine) continuity(w *seat, p principal, now int64) bool {
	old := w.Human
	if old.ID == "" || old.Until <= old.From || p.human.ID == "" {
		return false
	}
	if old.ID == p.human.ID {
		return old == p.human && (now < old.Until || p.Level == "expired")
	}
	if e.originalActive == nil || !e.originalActive(old.ID, p.DID) {
		return false
	}
	if now < old.Until {
		return p.strong()
	}
	if !p.strong() || p.human.From < old.From || p.human.From >= old.Until+7*day || p.human.Until <= now {
		return false
	}
	w.Human = p.human
	return true
}

// Invoked after the durable credential status has been revoked. Idempotent
// for retries. No identities or relationship edges leave the sealed store.
func (s *Service) RevokeHumanity(ctx context.Context, id string) error {
	if id == "" {
		return unavailable
	}
	e := s.policy.engine
	return e.db.update(ctx, nil, func(st *state) error {
		now := e.clock().Unix()
		if now < st.Last {
			return unavailable
		}
		st.Last = now
		for owner, app := range st.Apps {
			for _, w := range app.Seats {
				if w.Human.ID == id {
					st.end(owner, app, now, app.VC != nil && app.Deadline > now)
					break
				}
			}
		}
		return ctx.Err()
	})
}
