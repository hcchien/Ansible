package main

import (
	"context"
	"crypto/ecdh"
	"crypto/ed25519"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"os"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/trisaura/ansible_issuer/internal/trustedchain"
)

// Keep off unless a separately provisioned verifier, vault and keys exist.
// Never initialize an empty vault on startup: a missing row can mean data loss.
func configureTrustedChain(pool *pgxpool.Pool, mock bool) (*trustedchain.Service, io.Closer, error) {
	invalid := errors.New("isolated witness configuration unavailable")
	if os.Getenv("ELIX_CV_ENABLED") != "true" {
		return nil, nil, nil
	}
	if pool == nil || mock {
		return nil, nil, invalid
	}
	pilot := os.Getenv("ELIX_CV_PASSPORT_PILOT") == "true"
	production := os.Getenv("ELIX_CV_PRODUCTION") == "true"
	if pilot && (!validPilotTarget(os.Getenv("K_SERVICE"), os.Getenv("ISSUER_URL"), production) || os.Getenv("ELIX_CV_MOBILE") != "true") {
		return nil, nil, invalid
	}
	c := trustedchain.Config{
		Pool: pool,

		Issuer:          os.Getenv("ELIX_CV_ISSUER_DID"),
		IOSApproved:     os.Getenv("ELIX_CV_IOS_APPROVED") == "true",
		AndroidApproved: os.Getenv("ELIX_CV_ANDROID_APPROVED") == "true",
		StopApply:       os.Getenv("ELIX_CV_ALLOW_APPLY") != "true",
		StopIssue:       os.Getenv("ELIX_CV_ALLOW_ISSUE") != "true",
		Hide:            os.Getenv("ELIX_CV_ALLOW_DISPLAY") != "true",
	}
	for name, target := range map[string]*[32]byte{
		"VAULT_KEY":    &c.VaultKey,
		"TICKET_KEY":   &c.TicketKey,
		"INDEX_KEY":    &c.IndexKey,
		"SIGNING_SEED": &c.SigningSeed,
	} {
		raw, err := hex.DecodeString(os.Getenv("ELIX_CV_" + name))
		if err != nil || len(raw) != 32 {
			return nil, nil, invalid
		}
		copy(target[:], raw)
		clear(raw)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if pilot {
		c.IOSApproved = true
		c.AndroidApproved = false
		c.Hide = true
		c.Authority = trustedchain.NewPassportPilot(c, production)
		if os.Getenv("ELIX_CV_PROVISION") == "true" && trustedchain.ProvisionPilot(ctx, pool) != nil {
			return nil, nil, invalid
		}
	} else {
		directory, err := hex.DecodeString(os.Getenv("ELIX_CV_DIRECTORY_PUBLIC_KEY"))
		if err != nil {
			return nil, nil, invalid
		}
		auth, err := trustedchain.NewVerifier(os.Getenv("ELIX_CV_VERIFIER_SOCKET"), directory)
		if err != nil {
			return nil, nil, invalid
		}
		c.Authority = auth
	}
	var ok bool
	if pool.QueryRow(ctx, "SELECT EXISTS (SELECT 1 FROM verified_nullifiers.cv_vault WHERE singleton) AND to_regclass('verified_nullifiers.cv_tickets') IS NOT NULL").Scan(&ok) != nil || !ok {
		return nil, nil, invalid
	}
	service, err := trustedchain.NewService(c)
	if err != nil {
		return nil, nil, invalid
	}
	if os.Getenv("ELIX_CV_MOBILE") == "true" {
		if os.Getenv("ELIX_CV_DEVICECHECK_P8") != "" && os.Getenv("ELIX_CV_DEVICECHECK_BIT0_RESERVED") != "true" {
			return nil, nil, invalid
		}
		mobile := trustedchain.MobileConfig{AppleTeam: os.Getenv("ELIX_CV_APPLE_TEAM"), AppleKeyID: os.Getenv("ELIX_CV_DEVICECHECK_KEY_ID"), ApplePrivateKey: []byte(os.Getenv("ELIX_CV_DEVICECHECK_P8"))}
		for name, target := range map[string]*[32]byte{"AUTH_KEY": &mobile.Relay, "TRANSPORT_KEY": &mobile.Transport} {
			raw, err := hex.DecodeString(os.Getenv("ELIX_CV_" + name))
			if err != nil || len(raw) != 32 {
				return nil, nil, invalid
			}
			copy(target[:], raw)
			clear(raw)
		}
		if pilot && production {
			key, err := ecdh.X25519().NewPrivateKey(mobile.Transport[:])
			if err != nil || hex.EncodeToString(key.PublicKey().Bytes()) != os.Getenv("ELIX_CV_TRANSPORT_PUBLIC_KEY") ||
				hex.EncodeToString(ed25519.NewKeyFromSeed(c.SigningSeed[:]).Public().(ed25519.PublicKey)) != os.Getenv("ELIX_CV_VERIFY_KEY") {
				return nil, nil, invalid
			}
		}
		if service.EnableMobile(mobile) != nil {
			return nil, nil, invalid
		}
	}
	if pilot {
		if os.Getenv("ELIX_CV_PROVISION") == "true" && service.CheckPilot(ctx) != nil {
			return nil, nil, invalid
		}
		return service, nil, nil
	}
	listener, err := service.ListenPrivate(os.Getenv("ELIX_CV_GRANT_SOCKET"))
	if err != nil {
		return nil, nil, invalid
	}
	return service, listener, nil
}

// The passport pilot requires separate explicit consent to enable the status endpoint.
func registerTrustedChainConsensus(mux *http.ServeMux, service *trustedchain.Service) {
	if service == nil || (os.Getenv("ELIX_CV_PASSPORT_PILOT") == "true" && os.Getenv("ELIX_CV_ALLOW_CONSENSUS") != "true") {
		return
	}
	key, err := hex.DecodeString(os.Getenv("ELIX_CV_CONSENSUS_KEY"))
	if err != nil || len(key) != 32 {
		return
	}
	defer clear(key)
	for _, name := range []string{"VAULT_KEY", "TICKET_KEY", "INDEX_KEY", "SIGNING_SEED", "AUTH_KEY", "TRANSPORT_KEY"} {
		if other, err := hex.DecodeString(os.Getenv("ELIX_CV_" + name)); err == nil {
			reuse := len(other) == 32 && [32]byte(other) == [32]byte(key)
			clear(other)
			if reuse {
				return
			}
		}
	}
	service.RegisterConsensusStatus(mux, [32]byte(key))
}

func validPilotTarget(service, origin string, production bool) bool {
	if production {
		return service == "issuer-prod" && origin == "https://issuer.elix.cool"
	}
	return service == "issuer-dev" && origin == "https://issuer-dev.elix.cool"
}
