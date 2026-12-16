package trustedchain

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

type testChannel struct {
	actor string
	key   []byte
}

func (c testChannel) open(r *http.Request, input []byte) (string, []byte, func([]byte) ([]byte, error), error) {
	box, _ := aead(c.key)
	plain, err := box.Open(nil, nil, input, []byte(r.Method+r.URL.Path))
	return c.actor, plain, func(b []byte) ([]byte, error) { return box.Seal(nil, nil, b, []byte("response")), nil }, err
}
func TestChannel(t *testing.T) {
	l := newLab()
	h, _, _ := l.issue(t)
	transport := testChannel{h, []byte(nonce()[:32])}
	box, _ := aead(transport.key)
	handler := api{l.engine, transport}
	path := "/trusted-chain/v1/me"
	for _, body := range []string{`{"action":"me","tier":2}`, `{"action":"me","action":"me"}`, `{"Action":"me"}`, `{"action":"me","target":null}`, `{"action":"me"}`, "bad"} {
		in := box.Seal(nil, nil, []byte(body), []byte("GET"+path))
		if body == "bad" {
			in = []byte(body)
		}
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, httptest.NewRequest("GET", path, bytes.NewReader(in)))
		check(t, w.Header().Get("Cache-Control") == "private, no-store")
		if body != `{"action":"me"}` {
			check(t, w.Code == 403)
			continue
		}
		check(t, w.Code == 200 && !bytes.Contains(w.Body.Bytes(), []byte("did:")))
		raw, err := box.Open(nil, nil, w.Body.Bytes(), []byte("response"))
		var r result
		check(t, err == nil && json.Unmarshal(raw, &r) == nil && r.VC != nil)
	}
}
func TestStatus(t *testing.T) {
	l := newLab()
	h, a, _ := l.issue(t)
	get := func(show bool) {
		raw, sig, err := l.status(context.Background(), l.people[h].DID, nonce())
		var values []any
		check(t, err == nil && ed25519.Verify(l.signer.Public().(ed25519.PublicKey), raw, sig) && json.Unmarshal(raw, &values) == nil && len(values) == 6 && values[4] == show)
	}
	get(false)
	l.call(h, command{Action: "visibility", Version: l.get(h).Version, Public: true})
	get(true)
	l.call(a, command{Action: "withdraw", Target: l.get(a).Receipts[0]})
	get(false)
}

func TestExplicitDecision(t *testing.T) {
	c := command{Action: "confirm", At: 12, Version: 2, Target: nonce(), Intent: nonce(), Code: "012345", Signature: enc.EncodeToString(make([]byte, 64))}
	raw, _ := json.Marshal(c)
	var got command
	check(t, !decodeCommand(raw, &got))
	for _, decision := range []string{"true", "false", "null", "0"} {
		input := append(bytes.Clone(raw[:len(raw)-1]), []byte(`,"accept":`+decision+"}")...)
		ok := decodeCommand(input, &got)
		check(t, ok == (decision == "true" || decision == "false"))
		if ok {
			check(t, got.Accept == (decision == "true"))
		}
	}
}
