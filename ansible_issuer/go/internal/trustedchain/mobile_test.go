package trustedchain

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func relayProof(m *mobileGateway, did, commitment string, expires int64) string {
	raw, _ := json.Marshal([]any{"elix:cv:authorization:v1", did, "ios", commitment, nonce(), expires})
	mac := hmac.New(sha256.New, m.relay[:])
	mac.Write(raw)
	return enc.EncodeToString(raw) + "." + enc.EncodeToString(mac.Sum(nil))
}
func TestGrantBinding(t *testing.T) {
	m := new(mobileGateway)
	rand.Read(m.relay[:])
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	did := "did:elix:z" + strings.Repeat("a", 52)
	body, _ := json.Marshal(mobileRequest{Device: enc.EncodeToString(pub), Salt: nonce(), Action: "me"})
	digest := sha256.Sum256(body)
	auth := relayProof(m, did, enc.EncodeToString(digest[:]), 160)
	b := mobileBody{auth, body, ed25519.Sign(priv, []byte(mobileDomain+":"+auth))}
	got, _, _, err := m.verify(b, 100)
	check(t, err == nil && got == did)
	for _, now := range []int64{99, 160, 999} {
		_, _, _, err = m.verify(b, now)
		check(t, err != nil)
	}
	b.Request = append(b.Request, ' ')
	_, _, _, err = m.verify(b, 100)
	check(t, err != nil)
	b.Request = body
	b.Signature[0] ^= 1
	_, _, _, err = m.verify(b, 100)
	check(t, err != nil)
}
func TestTwoPhonesCannotFillThreeRoles(t *testing.T) {
	l := newLab()
	h, a, b := l.add("reader", "lv0"), l.add("A", "lv2"), l.add("B", "lv2")
	original, priv := l.people[b], l.keys[b]
	p := l.people[b]
	p.Device = l.people[a].Device
	p.Key = l.people[a].Key
	p.Source = "tw_fido"
	l.people[b] = p
	l.keys[b] = l.keys[a]
	check(t, l.apply(h).Phase == "pending" && l.attest(h, a).Used == 1)
	check(t, l.attest(h, a).Error != "" && l.get(h).VC == nil)
	check(t, l.call(b, command{Action: "scan", Target: l.qr(h).QR}).Error == "device_unavailable" && l.get(b).Used == 0 && l.get(h).Progress == 1 && l.get(h).VC == nil)
	l.people[b], l.keys[b] = original, priv
	check(t, l.attest(h, b).Used == 1)
	vc := l.get(h).VC
	check(t, vc != nil && vc.Until == l.now+180*day)
	check(t, l.call(a, command{Action: "withdraw", Target: l.get(a).Receipts[0]}).Error == "")
	check(t, l.get(h).VC == nil && l.get(h).Phase == "cooldown" && l.get(h).Until == l.now+30*day)
	check(t, l.db.update(context.Background(), nil, func(s *state) error {
		check(t, !l.validCredential(vc, vc.Subject, vc.Until, s))
		return nil
	}) == nil)
}

type appleTransport func(*http.Request) (*http.Response, error)

func (f appleTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
func TestAppleCheckBoundary(t *testing.T) {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	token := base64.StdEncoding.EncodeToString(make([]byte, 32))
	a := appleDeviceCheck{team: "test", kid: "test", signing: key}
	for _, tc := range []struct {
		update       bool
		code         int
		body         string
		marked, fail bool
	}{
		{false, 200, `{"bit0":true,"bit1":false}`, true, false},
		{false, 200, "Bit State Not Found", false, false},
		{false, 200, "{}", false, true}, {false, 503, "", false, true}, {true, 200, "", true, false},
	} {
		a.client = &http.Client{Transport: appleTransport(func(r *http.Request) (*http.Response, error) {
			var body map[string]any
			check(t, r.URL.Host == "api.devicecheck.apple.com" && strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") && json.NewDecoder(r.Body).Decode(&body) == nil)
			check(t, body["device_token"] == token && body["bit1"] == nil && (body["bit0"] == true) == tc.update)
			return &http.Response{StatusCode: tc.code, Body: io.NopCloser(strings.NewReader(tc.body))}, nil
		})}
		marked, err := a.call(context.Background(), token, tc.update)
		check(t, marked == tc.marked && (err != nil) == tc.fail)
	}
}
func TestDartMobileGrant(t *testing.T) {
	url := os.Getenv("CV_TEST_DB")
	if url == "" || os.Getenv("CV_INTEROP") != "1" {
		t.Skip("requires disposable database and Dart")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	pool, err := pgxpool.New(ctx, url)
	check(t, err == nil && pool.Config().ConnConfig.Database == "cv_synthetic_test")
	defer pool.Close()
	_, err = pool.Exec(ctx, Schema)
	check(t, err == nil)
	_, err = pool.Exec(ctx, "INSERT INTO verified_nullifiers.cv_vault VALUES(true,0,'')")
	check(t, err == nil)
	defer pool.Exec(ctx, "DELETE FROM verified_nullifiers.cv_vault WHERE singleton")
	cmd := exec.CommandContext(ctx, "dart", "tool/community_grant_flow.dart")
	cmd.Dir = "../../../../ansible_node/app"
	in, err := cmd.StdinPipe()
	check(t, err == nil)
	defer in.Close()
	out, err := cmd.StdoutPipe()
	check(t, err == nil)
	check(t, cmd.Start() == nil)
	send := json.NewEncoder(in)
	receive := json.NewDecoder(out)
	priv, _ := ecdh.X25519().GenerateKey(rand.Reader)
	m := &mobileGateway{secret: priv}
	rand.Read(m.relay[:])
	check(t, send.Encode(map[string]any{"key": priv.PublicKey().Bytes()}) == nil)
	var req struct{ Digest, Key string }
	check(t, receive.Decode(&req) == nil)
	pub, err := enc.DecodeString(req.Key)
	check(t, err == nil)
	did := "did:elix:z" + strings.Repeat("a", 52)
	a := &testMobileAuthority{localAuthority{principal{DID: did, Root: nonce(), Level: "lv0", Key: pub, Device: req.Key, Integrity: true, Possession: true, Fresh: true}}}
	c := Config{Pool: pool, Authority: a, Issuer: "did:elix:z" + strings.Repeat("b", 51) + "q"}
	for _, k := range []*[32]byte{&c.VaultKey, &c.TicketKey, &c.IndexKey, &c.SigningSeed} {
		rand.Read(k[:])
	}
	s, err := NewService(c)
	check(t, err == nil)
	s.mobile = m
	check(t, send.Encode(relayProof(m, did, req.Digest, time.Now().Unix()+60)) == nil)
	post := func(body []byte) *httptest.ResponseRecorder {
		r := httptest.NewRequest("POST", exchangePath, bytes.NewReader(body))
		r.Header.Set("Content-Type", "application/octet-stream")
		w := httptest.NewRecorder()
		s.exchangeHTTP(w, r)
		return w
	}
	for i := 0; i < 2; i++ {
		var packet struct{ Body []byte }
		check(t, receive.Decode(&packet) == nil && !bytes.Contains(packet.Body, []byte(did)))
		w := post(packet.Body)
		check(t, w.Code == 200 && post(packet.Body).Code == 403)
		check(t, send.Encode(w.Body.Bytes()) == nil)
	}
	in.Close()
	check(t, cmd.Wait() == nil)
}

type testMobileAuthority struct{ localAuthority }

func (a *testMobileAuthority) Authenticate(_ context.Context, proof []byte, action string) (string, string, error) {
	var p []string
	if json.Unmarshal(proof, &p) != nil || len(p) != 6 || p[1] != a.p.DID || p[3] != a.p.Device || p[4] != action {
		return "", "", unavailable
	}
	return a.p.DID, "ios", nil
}

func TestConfirmRejectsDuplicateDeviceEvenAfterScan(t *testing.T) {
	l := newLab()
	h, first, second := l.add("reader", "lv0"), l.add("first", "lv2"), l.add("second", "lv2")
	check(t, l.apply(h).Phase == "pending" && l.attest(h, first).Used == 1)
	confirm := l.prepare(h, second)
	// Simulate an outstanding challenge accepted by an older worker.
	p := l.people[second]
	p.Device = l.people[first].Device
	l.people[second] = p
	check(t, l.db.update(context.Background(), nil, func(s *state) error {
		s.Apps[h].Scan.Device = s.Apps[h].Seats[0].Device
		return nil
	}) == nil)
	check(t, l.call(second, confirm).Error == "device_unavailable")
	check(t, l.get(h).Progress == 1 && l.get(h).VC == nil && l.get(second).Used == 0)
}
