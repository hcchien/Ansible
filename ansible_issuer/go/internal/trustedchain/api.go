package trustedchain

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"io"
	"net/http"
	"regexp"
	"strings"
)

// A trusted client-integrity/session adapter opens the authenticated envelope,
// checks caller, request method, path, nonce and device key, and seals the reply.
// No plaintext fallback. No adapter is installed on public routes.
type channel interface {
	open(*http.Request, []byte) (actor string, plain []byte, reply func([]byte) ([]byte, error), err error)
}
type api struct {
	engine    *engine
	transport channel
}

func (a api) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("Content-Type", "application/octet-stream")
	reject := func() { w.WriteHeader(403) }
	const base = "/trusted-chain/v1/"
	if a.transport == nil || a.engine == nil || !strings.HasPrefix(r.URL.Path, base) || r.URL.RawQuery != "" {
		reject()
		return
	}
	b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 8192))
	if err != nil {
		reject()
		return
	}
	actor, plain, seal, err := a.transport.open(r, b)
	if err != nil || actor == "" || seal == nil {
		reject()
		return
	}
	defer clear(plain)
	var c command
	if !decodeCommand(plain, &c) {
		reject()
		return
	}
	routes := map[string]string{
		"apply": "POST applications", "challenge": "POST applications/" + c.Target + "/challenges",
		"scan": "POST scans", "confirm": "POST confirmations", "me": "GET me", "cancel": "DELETE applications/" + c.Target,
		"withdraw": "DELETE attestations/" + c.Target, "revoke": "DELETE me/credential", "transfer": "POST me/device-transfer",
		"lost": "POST me/lost", "visibility": "PUT me/visibility"}
	if routes[c.Action] != r.Method+" "+strings.TrimPrefix(r.URL.Path, base) || strings.ContainsAny(c.Target, "/.") {
		reject()
		return
	}
	out := a.engine.run(r.Context(), actor, c)
	raw, _ := json.Marshal(out)
	defer clear(raw)
	response, err := seal(raw)
	if err != nil {
		reject()
		return
	}
	w.Write(response)
}

// Status is produced only for a fresh private Relay challenge. No VC or edges
// are transmitted. A missing or invalid response must hide the badge.
func (e *engine) status(ctx context.Context, did, challenge string) ([]byte, []byte, error) {
	if !strings.HasPrefix(did, "did:example:") || !opaqueFormat.MatchString(challenge) {
		return nil, nil, unavailable
	}
	r := e.run(ctx, e.key("actor", did), command{Action: "me"})
	if r.Error != "" {
		return nil, nil, unavailable
	}
	visible := r.Phase == "active" && r.Public && r.VC != nil && r.VC.Subject == did
	now := e.clock().Unix()
	until := now + 15
	if visible {
		until = min(until, r.Until)
	}
	raw, _ := json.Marshal([]any{"elix:cv:status:v1", did, challenge, r.Version, visible, until})
	return raw, ed25519.Sign(e.signer, raw), nil
}

// Validate field presence before decoding. Go's struct decoder alone accepts
// duplicate names, case aliases and null in place of an explicit decision.
func decodeCommand(raw []byte, c *command) bool {
	d := json.NewDecoder(bytes.NewReader(raw))
	if start, err := d.Token(); err != nil || start != json.Delim('{') {
		return false
	}
	fields := map[string]bool{}
	for d.More() {
		name, err := d.Token()
		field, ok := name.(string)
		var value json.RawMessage
		if err != nil || !ok || fields[field] || d.Decode(&value) != nil || string(value) == "null" {
			return false
		}
		fields[field] = true
	}
	if json.Unmarshal(raw, c) != nil {
		return false
	}
	required := "action"
	if c.Action != "me" {
		required += " at version intent_id signature"
		if c.At < 0 || c.Version < 0 || !intentFormat.MatchString(c.Intent) || !signatureFormat.MatchString(c.Signature) {
			return false
		}
	}
	switch c.Action {
	case "apply":
		required += " accept"
	case "challenge", "scan", "cancel", "withdraw":
		required += " target"
	case "transfer":
		required += " target accept"
	case "confirm":
		required += " target code accept"
	case "visibility":
		required += " public"
	case "me", "lost", "revoke":
	default:
		return false
	}
	if fields["target"] && !opaqueFormat.MatchString(c.Target) || fields["code"] && !codeFormat.MatchString(c.Code) {
		return false
	}
	for _, key := range strings.Fields(required) {
		if !fields[key] {
			return false
		}
		delete(fields, key)
	}
	return len(fields) == 0
}

var (
	intentFormat    = regexp.MustCompile("^[A-Za-z0-9_-]{16,128}$")
	opaqueFormat    = regexp.MustCompile("^[A-Za-z0-9_-]{43}$")
	signatureFormat = regexp.MustCompile("^[A-Za-z0-9_-]{86}$")
	codeFormat      = regexp.MustCompile("^[0-9]{6}$")
)
