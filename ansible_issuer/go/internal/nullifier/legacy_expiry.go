package nullifier

import "time"

const (
	AttrTWNCitizen = "twn_citizen"
	AttrAge18Plus  = "age_18_plus"
)

func qualificationExpiries(credentials []map[string]any) (*time.Time, map[string]string) {
	var human *time.Time
	attrs := make(map[string]string)
	for _, credential := range credentials {
		raw, _ := credential["validUntil"].(string)
		until, err := time.Parse(time.RFC3339, raw)
		if err != nil {
			continue
		}
		types, _ := credential["type"].([]any)
		for _, typ := range types {
			switch typ {
			case "TrisAuraHumanityCredential":
				if human == nil || until.Before(*human) {
					t := until
					human = &t
				}
			case "NationalityCredential":
				attrs[AttrTWNCitizen] = until.Format(time.RFC3339)
			case "AgeOver18Credential":
				attrs[AttrAge18Plus] = until.Format(time.RFC3339)
			}
		}
	}
	return human, attrs
}
