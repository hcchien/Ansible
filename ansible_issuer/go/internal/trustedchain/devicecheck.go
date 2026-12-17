package trustedchain

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ecdsa"

	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

type appleDeviceCheck struct {
	team, kid string
	signing   *ecdsa.PrivateKey
	client    *http.Client
}

// TestFlight always talks to production DeviceCheck. No platform or URL is
// supplied by the caller. Only bit0 is reserved for this deployment.
func (a appleDeviceCheck) call(ctx context.Context, token string, update bool) (bool, error) {
	decoded, err := base64.StdEncoding.DecodeString(token)
	if err != nil || len(decoded) < 16 || len(decoded) > 2048 || base64.StdEncoding.EncodeToString(decoded) != token {
		return false, unavailable
	}
	defer clear(decoded)
	now := time.Now()
	jwtToken := jwt.NewWithClaims(jwt.SigningMethodES256, jwt.MapClaims{"iss": a.team, "iat": now.Unix()})
	jwtToken.Header["kid"] = a.kid
	auth, err := jwtToken.SignedString(a.signing)
	if err != nil {
		return false, unavailable
	}
	var uuid [16]byte
	rand.Read(uuid[:])
	uuid[6] = uuid[6]&15 | 64
	uuid[8] = uuid[8]&63 | 128
	transaction := fmt.Sprintf("%x-%x-%x-%x-%x", uuid[:4], uuid[4:6], uuid[6:8], uuid[8:10], uuid[10:])
	payload := map[string]any{"device_token": token, "timestamp": now.UnixMilli(), "transaction_id": transaction}
	op := "query_two_bits"
	if update {
		op = "update_two_bits"
		payload["bit0"] = true
	}
	raw, _ := json.Marshal(payload)
	defer clear(raw)
	req, err := http.NewRequestWithContext(ctx, "POST", "https://api.devicecheck.apple.com/v1/"+op, bytes.NewReader(raw))
	if err != nil {
		return false, unavailable
	}
	req.Header.Set("Authorization", "Bearer "+auth)
	req.Header.Set("Content-Type", "application/json")
	res, err := a.client.Do(req)
	if err != nil {
		return false, unavailable
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 2049))
	if err != nil || len(data) > 2048 || res.StatusCode != 200 {
		return false, unavailable
	}
	if update {
		return true, nil
	}
	if string(bytes.TrimSpace(data)) == "Bit State Not Found" {
		return false, nil
	}
	var state struct {
		Bit *bool `json:"bit0"`
	}
	if json.Unmarshal(data, &state) != nil || state.Bit == nil {
		return false, unavailable
	}
	return *state.Bit, nil
}

type MobileConfig struct {
	Transport, Relay      [32]byte
	AppleTeam, AppleKeyID string
	ApplePrivateKey       []byte
}

func (s *Service) EnableMobile(c MobileConfig) error {
	verifier, ok := s.auth.(interface {
		recognized(context.Context, string) bool
	})
	var directory []byte
	pilot, isPilot := s.auth.(*passportAuthority)
	if local, yes := s.auth.(*localVerifier); yes {
		directory = local.directory
	} else if !isPilot || len(c.ApplePrivateKey) == 0 {
		return unavailable
	}
	if !ok || c.Relay == [32]byte{} || c.Transport == [32]byte{} || c.Relay == c.Transport || bytes.Equal(directory, c.Relay[:]) || bytes.Equal(directory, c.Transport[:]) {
		return unavailable
	}
	e := s.policy.engine
	for _, secret := range [][]byte{e.index, e.signer.Seed(), e.db.key, s.tickets.key[:]} {
		if bytes.Equal(c.Relay[:], secret) || bytes.Equal(c.Transport[:], secret) || bytes.Equal(directory, secret) {
			return unavailable
		}
	}
	priv, err := ecdh.X25519().NewPrivateKey(c.Transport[:])
	if err != nil {
		return unavailable
	}
	m := &mobileGateway{secret: priv, relay: c.Relay}
	if len(c.ApplePrivateKey) > 0 {
		block, _ := pem.Decode(c.ApplePrivateKey)
		if block == nil || c.AppleTeam == "" || c.AppleKeyID == "" {
			return unavailable
		}
		key, err := x509.ParsePKCS8PrivateKey(block.Bytes)
		signing, ok := key.(*ecdsa.PrivateKey)
		if err != nil || !ok || signing.Curve != elliptic.P256() {
			return unavailable
		}
		apple := appleDeviceCheck{c.AppleTeam, c.AppleKeyID, signing, &http.Client{Timeout: 4 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
		m.check = func(ctx context.Context, device, action, token, update string) error {
			marked, err := apple.call(ctx, token, false)
			if err != nil {
				return unavailable
			}
			if isPilot && action == "challenge" && (!marked || !pilot.recognized(ctx, e.key("device", device))) {
				return unavailable
			}
			if action != "apply" && action != "transfer" {
				return nil
			}
			// Serialize enrollment across all workers. A marked device with a new
			// key must go through recovery. Never infer a stable ID from Apple bits.
			if marked {
				if !verifier.recognized(ctx, e.key("device", device)) {
					return unavailable
				}
				if isPilot {
					return pilot.mark(ctx, e.key("device", device))
				}
				return nil
			}
			if update == token {
				return unavailable
			}
			_, err = apple.call(ctx, update, true)
			if err == nil && isPilot {
				return pilot.mark(ctx, e.key("device", device))
			}
			return err
		}
	}

	if isPilot {
		pilot.relay = c.Relay
	}
	s.mobile = m
	return nil
}
