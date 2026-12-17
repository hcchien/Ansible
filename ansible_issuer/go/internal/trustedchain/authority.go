package trustedchain

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"time"
)

// The isolated verifier and issuer share a private volume, never a public
// proxy. Only the verifier may consume proofs and assert device reservations.
type localVerifier struct {
	client    *http.Client
	directory ed25519.PublicKey
}
type reservation struct {
	Device, Lease string
	Until         int64
}
type query struct {
	Recognize string       `json:",omitempty"`
	Reserve   *reservation `json:",omitempty"`
	Nonce     string
	Proof     []byte `json:",omitempty"`
	Action    string `json:",omitempty"`
	Index     string `json:",omitempty"`
}
type answer struct {
	Signature            []byte
	Recognized           bool
	Held                 bool
	Nonce, DID, Platform string
	Subject              Subject
	Evidence             Evidence
}

func privatePath(path string) bool {
	dir, err := os.Stat(filepath.Dir(path))
	return filepath.IsAbs(path) && filepath.Clean(path) == path && err == nil && dir.IsDir() && dir.Mode().Perm()&0077 == 0
}
func NewVerifier(path string, public []byte) (Authority, error) {
	if len(public) != 32 || bytes.Equal(public, make([]byte, 32)) || !privatePath(path) {
		return nil, unavailable
	}
	info, err := os.Lstat(path)
	if err != nil || info.Mode()&os.ModeSocket == 0 {
		return nil, unavailable
	}
	transport := &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "unix", path)
	}, MaxConnsPerHost: 8, DisableCompression: true}
	return &localVerifier{directory: bytes.Clone(public), client: &http.Client{Transport: transport, Timeout: 2 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}, nil
}
func (v *localVerifier) request(ctx context.Context, q query) (answer, error) {
	q.Nonce = nonce()
	body, err := json.Marshal(q)
	if err != nil {
		return answer{}, unavailable
	}
	defer clear(body)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, "http://isolated/verify", bytes.NewReader(body))
	if err != nil {
		return answer{}, unavailable
	}
	req.Header.Set("Content-Type", "application/json")
	res, err := v.client.Do(req)
	if err != nil {
		return answer{}, unavailable
	}
	defer res.Body.Close()
	var a answer
	if res.StatusCode != 200 || !readPrivate(res.Body, &a) || a.Nonce != q.Nonce {
		return answer{}, unavailable
	}
	if len(v.directory) != 32 {
		return answer{}, unavailable
	}
	sig := a.Signature
	a.Signature = nil
	signed, err := json.Marshal([]any{"elix:cv:directory:v1", q, a})
	if err != nil || !ed25519.Verify(v.directory, signed, sig) {
		return answer{}, unavailable
	}
	return a, nil
}
func (v *localVerifier) recognized(ctx context.Context, index string) bool {
	a, err := v.request(ctx, query{Recognize: index})
	return err == nil && a.Recognized
}
func readPrivate(r io.Reader, out any) bool {
	raw, err := io.ReadAll(io.LimitReader(r, 16385))
	defer clear(raw)
	if err != nil || len(raw) > 16384 {
		return false
	}
	d := json.NewDecoder(bytes.NewReader(raw))
	d.DisallowUnknownFields()
	return d.Decode(out) == nil && d.Decode(new(any)) == io.EOF
}
func (v *localVerifier) Authenticate(ctx context.Context, proof []byte, action string) (string, string, error) {
	if len(proof) == 0 || len(proof) > 8192 || len(action) == 0 || len(action) > 32 {
		return "", "", unavailable
	}
	a, err := v.request(ctx, query{Proof: proof, Action: action})
	return a.DID, a.Platform, err
}
func (v *localVerifier) Resolve(ctx context.Context, index string) (Subject, Evidence, error) {
	if !opaqueFormat.MatchString(index) {
		return Subject{}, Evidence{}, unavailable
	}
	a, err := v.request(ctx, query{Index: index})
	if err != nil || !formalDID.MatchString(a.Subject.DID) || !a.Evidence.CrossSource ||
		a.Evidence.ValidUntil.IsZero() || a.Subject.Root == "" {
		return Subject{}, Evidence{}, unavailable
	}
	if !opaqueFormat.MatchString(a.Subject.Root) || a.Subject.Root == a.Evidence.Hash ||
		(a.Subject.Level == "lv2" && (a.Evidence.Account != a.Subject.DID || a.Evidence.Hash == "")) {
		return Subject{}, Evidence{}, unavailable
	}
	return a.Subject, a.Evidence, nil
}

// Reserve before signing. The verifier durably holds the device before
// replying. Never release on a timeout: the local commit may have succeeded.
func (v *localVerifier) Reserve(ctx context.Context, device, lease string, until int64) bool {
	a, err := v.request(ctx, query{Reserve: &reservation{device, lease, until}})
	return err == nil && a.Held
}

// Reconcile a single opaque slot after an uncertain commit, cancellation,
// transfer or expiry. Take the same lock as issuance so a pending transaction
// cannot be mistaken for an abandoned reservation.
func (s *Service) reconcile(ctx context.Context, device string) (reservation, int64, error) {
	e := s.policy.engine
	var version int64
	var slot reservation
	if !opaqueFormat.MatchString(device) {
		return slot, 0, unavailable
	}
	err := e.db.update(ctx, nil, func(st *state) error {
		now := e.clock().Unix()
		if st.Last > now {
			return unavailable
		}
		version = st.Version
		if until := st.Devices[device]; until > now {
			slot.Until = until
		}
		for _, app := range st.Apps {
			if app.Device == device && app.Deadline > now {
				slot.Lease = e.lease(device, app.ID)
				slot.Until = app.Deadline
				break
			}
		}
		return nil
	})
	return slot, version, err
}

func (s *Service) privateControl(w http.ResponseWriter, r *http.Request) {
	if r.URL.RequestURI() != "/reconcile" {
		s.privateGrant(w, r)
		return
	}
	w.Header().Set("Cache-Control", "private, no-store")
	var in struct{ Device, Nonce string }
	if r.Method != "POST" || r.Header.Get("Content-Type") != "application/json" || !readPrivate(r.Body, &in) || !opaqueFormat.MatchString(in.Nonce) {
		w.WriteHeader(403)
		return
	}
	slot, version, err := s.reconcile(r.Context(), in.Device)
	if err != nil {
		w.WriteHeader(503)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]any{"nonce": in.Nonce, "version": version, "lease": slot.Lease, "until": slot.Until})
}

// Ticket delivery is restricted to the authenticated verifier's private
// channel. The network exchange never exposes ticket keys or accepts DIDs.
func (s *Service) privateGrant(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	var in struct {
		Action string
		Proof  []byte
	}
	if s.mobile != nil || r.Method != "POST" || r.URL.RequestURI() != "/grant" || r.Header.Get("Content-Type") != "application/json" || !readPrivate(r.Body, &in) || len(in.Proof) == 0 {
		w.WriteHeader(403)
		return
	}
	defer clear(in.Proof)
	id, g, err := s.Ticket(r.Context(), in.Proof, in.Action)
	if err != nil {
		w.WriteHeader(403)
		return
	}
	defer clear(g.Request[:])
	defer clear(g.Response[:])
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]any{"id": id[:], "request": g.Request[:], "response": g.Response[:], "expires": g.Expires})
}

func (s *Service) ListenPrivate(path string) (io.Closer, error) {
	if !privatePath(path) {
		return nil, unavailable
	}
	l, err := net.Listen("unix", path)
	if err != nil {
		return nil, unavailable
	}
	if os.Chmod(path, 0600) != nil {
		l.Close()
		return nil, unavailable
	}
	srv := &http.Server{Handler: http.HandlerFunc(s.privateControl), ReadTimeout: 5 * time.Second, WriteTimeout: 8 * time.Second, IdleTimeout: 10 * time.Second, MaxHeaderBytes: 4096}
	go srv.Serve(l)
	return srv, nil
}
