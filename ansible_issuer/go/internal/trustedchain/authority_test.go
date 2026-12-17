package trustedchain

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestPrivateVerifierBoundary(t *testing.T) {
	url := os.Getenv("CV_TEST_DB")
	if url == "" {
		t.Skip("requires disposable Postgres")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	check(t, err == nil && pool.Config().ConnConfig.Database == "cv_synthetic_test")
	defer pool.Close()
	_, err = pool.Exec(ctx, Schema)
	check(t, err == nil)
	dir, err := os.MkdirTemp("/tmp", "cv-")
	check(t, err == nil)
	defer os.RemoveAll(dir)
	l, err := net.Listen("unix", dir+"/v")
	check(t, err == nil)
	pub, _, _ := ed25519.GenerateKey(rand.Reader)
	did := "did:elix:z" + strings.Repeat("a", 52)
	public, signing, _ := ed25519.GenerateKey(rand.Reader)
	root := nonce()
	var used, stale, tamper, single atomic.Bool
	server := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var q query
		if r.URL.RequestURI() != "/verify" || !readPrivate(r.Body, &q) {
			w.WriteHeader(403)
			return
		}
		out := answer{Nonce: q.Nonce}
		if stale.Load() {
			out.Nonce = "old"
		}
		if q.Reserve != nil {
			out.Held = opaqueFormat.MatchString(q.Reserve.Device) && opaqueFormat.MatchString(q.Reserve.Lease) && q.Reserve.Until > time.Now().Unix()
		} else if q.Index != "" {
			out.Subject = Subject{DID: did, Key: pub, Root: root, Level: "lv1", Device: "private", Fresh: true, Integrity: true, Possession: true, Recall: true}
			out.Evidence = Evidence{CrossSource: true, ValidUntil: time.Now().Add(time.Minute)}
		} else if q.Action == "me" && string(q.Proof) == "single" && !used.Swap(true) {
			out.DID = did
			out.Platform = "ios"
		} else {
			w.WriteHeader(403)
			return
		}
		if single.Load() {
			out.Evidence.Hash = root
		}
		message, _ := json.Marshal([]any{"elix:cv:directory:v1", q, out})
		out.Signature = ed25519.Sign(signing, message)
		if tamper.Load() {
			out.Subject.Root = nonce()
		}
		json.NewEncoder(w).Encode(out)
	})}
	go server.Serve(l)
	defer server.Close()
	auth, err := NewVerifier(dir+"/v", public)
	check(t, err == nil)
	tamper.Store(true)
	_, _, err = auth.Resolve(ctx, nonce())
	check(t, err != nil)
	tamper.Store(false)
	single.Store(true)
	_, _, err = auth.Resolve(ctx, nonce())
	check(t, err != nil)
	single.Store(false)
	c := Config{Pool: pool, Authority: auth, Issuer: "did:elix:z" + strings.Repeat("b", 51) + "q"}
	for _, k := range []*[32]byte{&c.VaultKey, &c.TicketKey, &c.IndexKey, &c.SigningSeed} {
		rand.Read(k[:])
	}
	s, err := NewService(c)
	check(t, err == nil)
	closer, err := s.ListenPrivate(dir + "/grant")
	check(t, err == nil)
	defer closer.Close()
	transport := &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "unix", dir+"/grant")
	}}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, Timeout: time.Second * 3}
	body, _ := json.Marshal(map[string]any{"Action": "me", "Proof": []byte("single")})
	for _, status := range []int{200, 403} {
		resp, err := client.Post("http://isolated/grant", "application/json", bytes.NewReader(body))
		check(t, err == nil && resp.StatusCode == status && resp.Header.Get("Cache-Control") == "private, no-store")
		if status == 200 {
			var got struct {
				ID, Request, Response []byte
				Expires               int64
			}
			check(t, readPrivate(resp.Body, &got) && len(got.ID) == 32 && len(got.Request) == 32 && len(got.Response) == 32)
			g, err := s.tickets.take(ctx, [32]byte(got.ID))
			check(t, err == nil && g.Actor == s.policy.engine.key("actor", did) && g.Action == "me")
		}
		resp.Body.Close()
	}
	_, err = pool.Exec(ctx, "INSERT INTO verified_nullifiers.cv_vault VALUES(true,0,'')")
	check(t, err == nil)
	defer pool.Exec(ctx, "DELETE FROM verified_nullifiers.cv_vault WHERE singleton")
	engine := s.scoped(ctx).engine
	device := engine.key("device", "private")
	check(t, engine.hold(device, nonce(), time.Now().Unix()+60))
	challenge := nonce()
	request, _ := json.Marshal(map[string]string{"Device": device, "Nonce": challenge})
	resp, err := client.Post("http://isolated/reconcile", "application/json", bytes.NewReader(request))
	check(t, err == nil && resp.StatusCode == 200)
	var state struct {
		Nonce, Lease   string
		Version, Until int64
	}
	check(t, readPrivate(resp.Body, &state) && state.Nonce == challenge && state.Lease == "" && state.Until == 0)
	resp.Body.Close()
	stale.Store(true)
	check(t, !engine.hold(device, nonce(), time.Now().Unix()+60))
	_, _, err = auth.Resolve(ctx, nonce())
	check(t, err != nil)
	m := http.NewServeMux()
	Register(m, s)
	r := httptest.NewRecorder()
	m.ServeHTTP(r, httptest.NewRequest("POST", "/grant", nil))
	check(t, r.Code == 404)
}
