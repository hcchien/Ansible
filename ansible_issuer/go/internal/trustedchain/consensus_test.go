package trustedchain

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestConsensusStatus(t *testing.T) {
	secret := [32]byte{12}
	clock := func() time.Time { return time.Unix(300, 0) }
	nonce := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	active := "did:elix:z" + strings.Repeat("a", 52)
	inactive := "did:elix:z" + strings.Repeat("b", 51) + "a"
	outage := false
	calls := 0
	h := consensusStatusHandler(secret, clock, func(_ context.Context, subjects []string) ([]string, error) {
		calls++
		if len(subjects) != 2 || subjects[0] != active || subjects[1] != inactive {
			t.Fatal("lookup was not one complete batch")
		}
		if outage {
			return nil, errors.New("backend offline")
		}
		return []string{active}, nil
	})

	query := consensusQuery{Nonce: nonce, IssuedAt: 300, Subjects: []string{active, inactive}}
	body, _ := json.Marshal(query)
	run := func(raw []byte, domain string, want int) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(http.MethodPost, consensusPath, bytes.NewReader(raw))
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set(consensusMAC, base64.RawURLEncoding.EncodeToString(censusMAC(secret, domain, raw)))
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != want || w.Header().Get("Cache-Control") != "private, no-store" {
			t.Fatalf("HTTP %d want %d", w.Code, want)
		}
		if want != 200 && (w.Body.Len() != 0 || w.Header().Get(consensusMAC) != "") {
			t.Fatal("error leaked report data")
		}
		return w
	}
	run(body, consensusResponseDomain, 403)
	run([]byte(strings.Replace(string(body), `"issued_at":300`, `"issued_at":284`, 1)), consensusRequestDomain, 403)
	run([]byte(strings.Replace(string(body), `"issued_at":300`, `"issued_at":300,"issued_at":300`, 1)), consensusRequestDomain, 403)
	if calls != 0 {
		t.Fatal("invalid request reached issuer lookup")
	}
	w := run(body, consensusRequestDomain, 200)
	if calls != 1 {
		t.Fatal("expected one lookup per batch")
	}
	var result struct {
		Nonce  string
		Active []string
	}
	if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil || result.Nonce != nonce || len(result.Active) != 1 || result.Active[0] != active {
		t.Fatal("unexpected response")
	}
	mac := base64.RawURLEncoding.EncodeToString(censusMAC(secret, consensusResponseDomain, w.Body.Bytes()))
	if w.Header().Get(consensusMAC) != mac {
		t.Fatal("response lacks valid MAC")
	}
	outage = true
	run(body, consensusRequestDomain, 503)
}
