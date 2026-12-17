package main

import "testing"

func TestPilotTarget(t *testing.T) {
	for _, service := range []string{"issuer-prod", "issuer-dev", "unknown"} {
		for _, origin := range []string{"https://issuer.elix.cool", "https://issuer-dev.elix.cool", ""} {
			for _, prod := range []bool{true, false} {
				want := prod && service == "issuer-prod" && origin == "https://issuer.elix.cool" || !prod && service == "issuer-dev" && origin == "https://issuer-dev.elix.cool"
				if validPilotTarget(service, origin, prod) != want {
					t.Fatal(service, origin, prod)
				}
			}
		}
	}
}
