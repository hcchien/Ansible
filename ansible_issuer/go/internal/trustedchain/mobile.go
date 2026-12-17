package trustedchain

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"
)

// The only public path is the encrypted exchange. A grant request is a
// one-use X25519 envelope, never a V3 session token or a cleartext operation.
const mobilePrefix = "ELIXCV01"
const mobileDomain = "elix:cv:grant:v1"

type mobileGateway struct {
	secret *ecdh.PrivateKey
	relay  [32]byte
	check  func(context.Context, string, string, string, string) error
}

type mobileBody struct {
	Authorization string `json:"authorization"`
	Request       []byte `json:"request"`
	Signature     []byte `json:"signature"`
}
type mobileRequest struct {
	Action string `json:"action"`
	Device string `json:"device"`
	Token  string `json:"token"`
	Update string `json:"update"`
	Salt   string `json:"salt"`
}

func (m *mobileGateway) verify(b mobileBody, now int64) (string, string, mobileRequest, error) {
	var r mobileRequest
	bad := func() (string, string, mobileRequest, error) { return "", "", mobileRequest{}, unavailable }
	text, mac, ok := strings.Cut(b.Authorization, ".")
	raw, err := enc.DecodeString(text)
	signature, err2 := enc.DecodeString(mac)
	tag := hmac.New(sha256.New, m.relay[:])
	tag.Write(raw)
	if !ok || err != nil || err2 != nil || !hmac.Equal(signature, tag.Sum(nil)) {
		return bad()
	}
	var domain, did, platform, commitment, nonce string
	var expires int64
	fields := []any{&domain, &did, &platform, &commitment, &nonce, &expires}
	if json.Unmarshal(raw, &fields) != nil || len(fields) != 6 || domain != "elix:cv:authorization:v1" ||
		!formalDID.MatchString(did) || platform != "ios" || !opaqueFormat.MatchString(nonce) || expires <= now || expires > now+60 {
		return bad()
	}
	digest := sha256.Sum256(b.Request)
	if commitment != enc.EncodeToString(digest[:]) || !readPrivate(bytes.NewReader(b.Request), &r) || !opaqueFormat.MatchString(r.Salt) || !opaqueFormat.MatchString(r.Device) {
		return bad()
	}
	pub, err := enc.DecodeString(r.Device)
	if err != nil || len(pub) != ed25519.PublicKeySize || enc.EncodeToString(pub) != r.Device ||
		!ed25519.Verify(pub, []byte(mobileDomain+":"+b.Authorization), b.Signature) {
		return bad()
	}
	return did, nonce, r, nil
}

func (s *Service) authorizeMobile(ctx context.Context, b mobileBody) ([]byte, error) {
	m := s.mobile
	now := s.policy.engine.clock().Unix()
	did, n, r, err := m.verify(b, now)
	if err != nil || !s.policy.permits("ios", command{Action: r.Action}) {
		return nil, unavailable
	}
	// The replay marker is a digest, not a redeemable grant. Expired markers
	// can be discarded only after the authorization can no longer be accepted.
	digest := sha256.Sum256([]byte(mobileDomain + ":" + n))
	pool := s.tickets.pool
	_, err = pool.Exec(ctx, "DELETE FROM verified_nullifiers.cv_tickets WHERE expires <= $1", now)
	if err != nil {
		return nil, unavailable
	}
	_, err = pool.Exec(ctx, "INSERT INTO verified_nullifiers.cv_tickets(digest,expires,sealed) VALUES($1,$2,'')", digest[:], now+120)
	if err != nil {
		return nil, unavailable
	}
	// Deliver only server-authenticated binding information to the private
	// verifier. Raw DeviceCheck tokens, session proofs and peer data stay out.
	proof, _ := json.Marshal([]string{"elix:cv:binding:v1", did, "ios", r.Device, r.Action, n})
	defer clear(proof)
	verified, platform, err := s.auth.Authenticate(ctx, proof, r.Action)
	if err != nil || verified != did || platform != "ios" {
		return nil, unavailable
	}
	actor := s.policy.engine.key("actor", did)
	scoped := s.scoped(ctx).engine
	p := scoped.lookup(actor)
	if !scoped.ready() || p.Device != r.Device || enc.EncodeToString(p.Key) != r.Device || !p.Fresh || !p.Possession || !p.Integrity {
		return nil, unavailable
	}
	if r.Action == "apply" && (scoped.stopApply || scoped.stopIssue || (p.Level != "lv0" && p.Level != "lv1")) {
		return nil, unavailable
	}
	if r.Action == "scan" && !p.strong() {
		return nil, unavailable
	}
	// A device recall outage must not trap a holder or prevent withdrawal.
	switch r.Action {
	case "apply", "challenge", "confirm", "scan", "transfer":
		if m.check == nil {
			return nil, unavailable
		}
		if err := func() error {
			if r.Action == "apply" || r.Action == "transfer" {
				tx, err := pool.Begin(ctx)
				if err != nil {
					return unavailable
				}
				defer tx.Rollback(context.Background())
				if _, err = tx.Exec(ctx, "SELECT pg_advisory_xact_lock(752481419)"); err != nil {
					return unavailable
				}
			}
			return m.check(ctx, r.Device, r.Action, r.Token, r.Update)
		}(); err != nil {
			return nil, unavailable
		}
	}
	id, g, err := s.tickets.issue(ctx, actor, r.Device, "ios", r.Action)
	if err != nil || g.Actor != s.policy.engine.key("actor", did) || g.Platform != "ios" || g.Device != r.Device {
		return nil, unavailable
	}
	defer clear(g.Request[:])
	defer clear(g.Response[:])
	return json.Marshal(map[string]any{"id": id[:], "request": g.Request[:], "response": g.Response[:], "expires": g.Expires})
}

func (m *mobileGateway) open(body []byte) (mobileBody, [32]byte, error) {
	var b mobileBody
	if len(body) < len(mobilePrefix)+32+28 || !bytes.HasPrefix(body, []byte(mobilePrefix)) {
		return b, [32]byte{}, unavailable
	}
	header := body[:len(mobilePrefix)+32]
	pub, err := ecdh.X25519().NewPublicKey(header[len(mobilePrefix):])
	if err != nil {
		return b, [32]byte{}, unavailable
	}
	shared, err := m.secret.ECDH(pub)
	if err != nil {
		return b, [32]byte{}, unavailable
	}
	defer clear(shared)
	key := mobileKey(shared, "request", header)
	defer clear(key[:])
	box, err := aead(key[:])
	if err != nil {
		return b, [32]byte{}, unavailable
	}
	raw, err := box.Open(nil, nil, body[len(header):], header)
	if err != nil {
		return b, [32]byte{}, unavailable
	}
	defer clear(raw)
	if !readPrivate(bytes.NewReader(raw), &b) {
		return b, [32]byte{}, unavailable
	}
	return b, mobileKey(shared, "response", header), nil
}
func mobileKey(shared []byte, direction string, header []byte) [32]byte {
	h := hmac.New(sha256.New, shared)
	h.Write([]byte(mobileDomain + ":" + direction + ":"))
	h.Write(header)
	return [32]byte(h.Sum(nil))
}

func (s *Service) exchangeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("Content-Type", "application/octet-stream")
	if r.Method != "POST" || r.URL.RequestURI() != exchangePath || r.Header.Get("Content-Type") != "application/octet-stream" || r.Header.Get("Content-Encoding") != "" {
		w.WriteHeader(403)
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 8192))
	if err != nil {
		w.WriteHeader(403)
		return
	}
	defer clear(body)
	if !bytes.HasPrefix(body, []byte(mobilePrefix)) {
		r.Body = io.NopCloser(bytes.NewReader(body))
		s.scoped(r.Context()).ServeHTTP(w, r)
		return
	}
	if s.mobile == nil {
		w.WriteHeader(503)
		return
	}
	input, key, err := s.mobile.open(body)
	if err != nil {
		w.WriteHeader(403)
		return
	}
	defer clear(key[:])
	defer clear(input.Request)
	ctx, cancel := context.WithTimeout(r.Context(), 12*time.Second)
	defer cancel()
	payload, err := s.authorizeMobile(ctx, input)
	if err != nil {
		w.WriteHeader(403)
		return
	}
	defer clear(payload)
	box, _ := aead(key[:])
	digest := sha256.Sum256(body)
	w.Write(box.Seal(nil, nil, payload, digest[:]))
}
