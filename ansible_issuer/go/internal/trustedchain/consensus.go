package trustedchain

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"time"
)

const (
	consensusPath           = "/trusted-chain/internal/v1/consensus-status"
	consensusMAC            = "X-Elix-Consensus-Mac"
	consensusRequestDomain  = "elix:cv:consensus-request:v1:"
	consensusResponseDomain = "elix:cv:consensus-response:v1:"
)

type consensusQuery struct {
	Nonce    string   `json:"nonce"`
	IssuedAt int64    `json:"issued_at"`
	Subjects []string `json:"subjects"`
}

func censusMAC(secret [32]byte, domain string, b []byte) []byte {
	h := hmac.New(sha256.New, secret[:])
	h.Write([]byte(domain))
	h.Write(b)
	return h.Sum(nil)
}

// RegisterConsensusStatus registers a machine-to-machine endpoint only when
// both the isolated issuer and a dedicated key are configured.
func (s *Service) RegisterConsensusStatus(mux *http.ServeMux, secret [32]byte) {
	if s == nil || secret == ([32]byte{}) {
		return
	}
	mux.Handle(consensusPath, consensusStatusHandler(secret, s.policy.engine.clock, s.consensusActive))
}

func (s *Service) consensusActive(ctx context.Context, subjects []string) ([]string, error) {
	e := s.scoped(ctx).engine
	active := make([]string, 0, len(subjects))
	err := e.db.update(ctx, nil, func(state *state) error {
		now := e.clock().Unix()
		if now < state.Last {
			return unavailable
		}
		state.Last = now
		e.sweep(state, now)
		for _, did := range subjects {
			if !e.accepts(did) {
				return unavailable
			}
			key := e.key("actor", did)
			app := state.Apps[key]
			if app == nil || app.Phase != "active" {
				continue
			}
			if !e.validCredential(app.VC, did, app.Deadline, state) {
				return unavailable
			}
			active = append(active, did)
		}
		if !e.ready() {
			return unavailable
		}
		return ctx.Err()
	})
	if err != nil {
		return nil, err
	}
	return active, nil
}

func consensusStatusHandler(secret [32]byte, clock func() time.Time, lookup func(context.Context, []string) ([]string, error)) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		reject := func() { w.WriteHeader(http.StatusForbidden) }
		if r.Method != http.MethodPost || r.URL.RequestURI() != consensusPath ||
			r.Header.Get("Content-Type") != "application/json" || len(r.Header.Values(consensusMAC)) != 1 {
			reject()
			return
		}
		raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 2048))
		if err != nil {
			reject()
			return
		}
		defer clear(raw)
		mac, err := base64.RawURLEncoding.Strict().DecodeString(r.Header.Get(consensusMAC))
		if err != nil || !hmac.Equal(mac, censusMAC(secret, consensusRequestDomain, raw)) {
			reject()
			return
		}
		// Fixed keys, no duplicates, no extra values, no nulls.
		dec := json.NewDecoder(bytes.NewReader(raw))
		start, err := dec.Token()
		if err != nil || start != json.Delim('{') {
			reject()
			return
		}
		fields := make(map[string]json.RawMessage, 3)
		for dec.More() {
			token, err := dec.Token()
			key, ok := token.(string)
			if err != nil || !ok || (key != "nonce" && key != "issued_at" && key != "subjects") || fields[key] != nil {
				reject()
				return
			}
			var field json.RawMessage
			if dec.Decode(&field) != nil || bytes.Equal(field, []byte("null")) {
				reject()
				return
			}
			fields[key] = field
		}
		end, err := dec.Token()
		if err != nil || end != json.Delim('}') || len(fields) != 3 {
			reject()
			return
		}
		if _, err := dec.Token(); err != io.EOF {
			reject()
			return
		}
		var req consensusQuery
		if json.Unmarshal(raw, &req) != nil || len(req.Nonce) != 43 || len(req.Subjects) == 0 || len(req.Subjects) > 16 {
			reject()
			return
		}
		nonce, err := base64.RawURLEncoding.Strict().DecodeString(req.Nonce)
		now := clock().Unix()
		if err != nil || len(nonce) != 32 || req.IssuedAt < now-15 || req.IssuedAt > now+15 {
			reject()
			return
		}
		seen := make(map[string]bool, len(req.Subjects))
		for _, did := range req.Subjects {
			if !formalDID.MatchString(did) || seen[did] {
				reject()
				return
			}
			seen[did] = true
		}

		ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
		defer cancel()
		active, err := lookup(ctx, req.Subjects)
		if err != nil || ctx.Err() != nil {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}

		body, err := json.Marshal(struct {
			Nonce    string   `json:"nonce"`
			IssuedAt int64    `json:"issued_at"`
			Active   []string `json:"active"`
		}{req.Nonce, clock().Unix(), active})
		if err != nil {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set(consensusMAC, base64.RawURLEncoding.EncodeToString(censusMAC(secret, consensusResponseDomain, body)))
		w.Write(body)
	})
}
