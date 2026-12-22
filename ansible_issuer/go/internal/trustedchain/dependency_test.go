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
