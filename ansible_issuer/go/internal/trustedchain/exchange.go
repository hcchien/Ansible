package trustedchain

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"io"
	"net/http"
)

const exchangePath = "/trusted-chain/v1/exchange"
const requestDomain = "elix:cv:request:v1:POST:" + exchangePath + ":"
const responseDomain = "elix:cv:response:v1:"

// The isolated session authority must atomically redeem a random single-use
// ticket, after checking current session, reauthentication and integrity.
// Neither credentials nor account identifiers come from the HTTP headers.
type grant struct {
	Actor, Device, Action, Platform string
	Issued, Expires                 int64
	Request, Response               [32]byte
}
type redeemTicket func(context.Context, [32]byte) (grant, error)
type exchange struct {
	engine                       *engine
	redeem                       redeemTicket
	directory                    directory
	iosApproved, androidApproved bool
}
type grantKey struct{}
type binding struct {
	actor, device, action string
	issued, expires       int64
}

func (x exchange) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("Content-Type", "application/octet-stream")
	reject := func() { w.WriteHeader(http.StatusForbidden) }
	if x.engine == nil || x.redeem == nil || r.Method != "POST" || r.URL.RequestURI() != exchangePath || r.Header.Get("Content-Type") != "application/octet-stream" || r.Header.Get("Content-Encoding") != "" {
		reject()
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 8192))
	if err != nil || len(body) < 32+12+16 {
		reject()
		return
	}
	ticket := [32]byte(body[:32])
	g, err := x.redeem(r.Context(), ticket)
	defer clear(g.Request[:])
	defer clear(g.Response[:])
	now := x.engine.clock().Unix()
	if err != nil || g.Actor == "" || g.Device == "" || now < g.Issued || g.Expires <= now || g.Issued < now-120 || g.Expires > g.Issued+120 || g.Request == g.Response || g.Request == [32]byte{} || g.Response == [32]byte{} {
		reject()
		return
	}
	box, err := aead(g.Request[:])
	if err != nil {
		reject()
		return
	}
	plain, err := box.Open(nil, nil, body[32:], append([]byte(requestDomain), ticket[:]...))
	if err != nil {
		reject()
		return
	}
	defer clear(plain)
	var c command
	if !decodeCommand(plain, &c) || c.Action != g.Action {
		reject()
		return
	}
	reply, err := aead(g.Response[:])
	if err != nil {
		reject()
		return
	}
	ctx := context.WithValue(r.Context(), grantKey{}, binding{g.Actor, g.Device, g.Action, g.Issued, g.Expires})
	scoped := x.engine
	if scoped.issuer == "" {
		scoped = x.directory.scoped(ctx, scoped)
	}
	if !x.permits(g.Platform, c) {
		reject()
		return
	}
	out := scoped.run(ctx, g.Actor, c)
	raw, err := json.Marshal(out)
	if err != nil {
		reject()
		return
	}
	defer clear(raw)
	digest := sha256.Sum256(body)
	w.Write(reply.Seal(nil, nil, raw, append([]byte(responseDomain), digest[:]...)))
}

// Platform comes from the verified grant, never a client-supplied flag.
// Unapproved platforms keep exit operations while enrollment stays closed.
func (x exchange) permits(platform string, c command) bool {
	if platform != "ios" && platform != "android" && platform != "web" {
		return false
	}
	approved := platform == "ios" && x.iosApproved || platform == "android" && x.androidApproved
	switch c.Action {
	case "me", "cancel", "withdraw", "revoke", "lost":
		return true
	case "visibility":
		return !c.Public || approved || platform == "web" && (x.iosApproved || x.androidApproved)
	case "apply", "scan", "challenge", "confirm", "transfer":
		return approved
	}
	return false
}
