package vc

import (
	"errors"
	"time"
)

// DemoMembership issues only a fixed, fictional sample, and only under the
// development issuer. No caller supplies a subject, claim or assurance tier.
func (iss *Issuer) DemoMembership() (map[string]any, error) {
	if !iss.SupportsDemoMembership() {
		return nil, errors.New("sample issuance disabled")
	}
	iss.demoMu.Lock()
	defer iss.demoMu.Unlock()
	if iss.demoCard != nil && time.Now().Before(iss.demoExpires) {
		return iss.demoCard, nil
	}
	card, err := iss.issue("DemoMembership", CredentialSubject{
		ID: "did:example:community-garden-guest",
	}, "", "", "")
	if err != nil {
		return nil, err
	}
	expires, err := time.Parse(time.RFC3339, card["validUntil"].(string))
	if err != nil {
		return nil, err
	}
	iss.demoCard, iss.demoExpires = card, expires
	return card, nil
}

func (iss *Issuer) SupportsDemoMembership() bool {
	return iss.issuerDID == "did:web:issuer-dev.elix.cool" && iss.issuerURL == "https://issuer-dev.elix.cool"
}
