package trustedchain

import "testing"

func TestHumanityContinuity(t *testing.T) {
	e := engine{originalActive: func(id, did string) bool { return id == "original" && did == "owner" }}
	old := humanGrant{"original", 10, 100}
	p := principal{Level: "lv2", Source: "passport_nfc", Root: "root", DID: "owner", human: humanGrant{"new", 101, 1000}}
	w := seat{Human: old}
	check(t, e.continuity(&w, p, 101) && w.Human == p.human)
	w.Human = old
	p.DID = "other"
	check(t, !e.continuity(&w, p, 101))
	p.DID = "owner"
	p.human.From = 100 + 7*day
	p.human.Until = p.human.From + 100
	check(t, !e.continuity(&w, p, p.human.From))
	check(t, !e.continuity(&seat{}, p, 101))
}

// Exercise the full passport-only path, including the first read after a long
// offline period. A replacement must never reset the applicant's deadline.
func TestWitnessGrantLifecycle(t *testing.T) {
	for _, scenario := range []string{"renew", "late", "replacedThenRevoked", "differentSubject", "revokeAfterRenewal"} {
		t.Run(scenario, func(t *testing.T) {
			l := newLab()
			l.passportOnly = true
			originalValid := true
			l.originalActive = func(id, did string) bool { return originalValid && id == "first" && did == "did:example:A" }
			h, a, b := l.add("holder", "lv1"), l.add("A", "lv2"), l.add("B", "lv2")
			p, q := l.people[a], l.people[b]
			p.human = humanGrant{"first", l.now - 10, l.now + day}
			q.human = humanGrant{"second", l.now - 10, l.now + 100*day}
			l.people[a], l.people[b] = p, q
			check(t, l.apply(h).Phase == "pending")
			l.attest(h, a)
			l.attest(h, b)
			issued := l.get(h)
			check(t, issued.VC != nil)
			if scenario == "replacedThenRevoked" {
				p.human = humanGrant{"replacement", l.now, l.now + 100*day}
				l.people[a] = p
				check(t, l.get(h).VC != nil)
				originalValid = false
			} else {
				l.now += day
				p.Level = "expired"
				p.expiredAt = l.now
				l.people[a] = p
				if scenario == "late" {
					l.now += 7 * day
				} else {
					r := l.get(h)
					check(t, r.Phase == "review" && r.VC == nil)
					l.now += day
				}
				p.Level = "lv2"
				p.human = humanGrant{"renewed", l.now, l.now + 100*day}
				if scenario == "differentSubject" {
					p.Root = "changed"
				}
				l.people[a] = p
				if scenario == "renew" || scenario == "revokeAfterRenewal" {
					r := l.get(h)
					check(t, r.Phase == "active" && r.Until == issued.Until && r.VC.Ref == issued.VC.Ref)
					if scenario == "renew" {
						return
					}
					p.Level = "revoked"
					l.people[a] = p
				}
			}
			r := l.get(h)
			check(t, r.Phase == "cooldown" && r.VC == nil)
		})
	}
}
