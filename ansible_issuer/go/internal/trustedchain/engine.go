package trustedchain

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"regexp"
	"time"
)

const day = 86400

// Supplied by the isolated verifier, never decoded from a client request.
// Root is an opaque canonical subject, shared across credentials and DID moves.
// An ambiguous or missing cross-source binding must return an empty Root.
type principal struct {
	DID, Handle, Root, Device, Level, Source string
	Key                                      ed25519.PublicKey
	Integrity, Possession, Recall, Fresh     bool
	expiredAt                                int64
	human                                    humanGrant
}

func (p principal) deviceOK() bool { return p.Device != "" && p.Integrity && p.Possession && p.Recall }
func (p principal) strong() bool {
	return p.Level == "lv2" && p.Root != "" && (p.Source == "passport_nfc" || p.Source == "tw_fido")
}

type command struct {
	At        int64  `json:"at"`
	Action    string `json:"action"`
	Intent    string `json:"intent_id"`
	Version   int64  `json:"version"`
	Target    string `json:"target,omitempty"`
	Code      string `json:"code,omitempty"`
	Accept    bool   `json:"accept,omitempty"`
	Public    bool   `json:"public,omitempty"`
	Signature string `json:"signature,omitempty"`
}
type credential struct {
	Type    string `json:"type"`
	Issuer  string `json:"issuer"`
	Subject string `json:"subject"`
	From    int64  `json:"valid_from"`
	Until   int64  `json:"valid_until"`
	Ref     string `json:"status"`
	Proof   string `json:"proof,omitempty"`
}
type result struct {
	ChallengeUntil int64       `json:"challenge_until,omitempty"`
	Scanned        bool        `json:"scanned,omitempty"`
	Version        int64       `json:"version"`
	ID             string      `json:"application,omitempty"`
	QR             string      `json:"challenge,omitempty"`
	Code           string      `json:"code,omitempty"`
	Handle         string      `json:"handle,omitempty"`
	Phase          string      `json:"phase,omitempty"`
	Progress       int         `json:"progress"`
	Used           int         `json:"used"`
	Public         bool        `json:"public"`
	Receipts       []string    `json:"receipts,omitempty"`
	VC             *credential `json:"credential,omitempty"`
	Until          int64       `json:"until,omitempty"`
	Error          string      `json:"error,omitempty"`
}

// Stored only inside the sealed vault. Never serialized into a public proof.
type humanGrant struct {
	ID          string
	From, Until int64
}
type seat struct {
	Subject, Controller, Receipt, Device string
	Human                                humanGrant
}
type challenge struct {
	Token, Code, Scanner, Device string
	Until                        int64
	HolderOK, WitnessOK          bool
}
type application struct {
	ID, Device, Root, Phase, Pair string
	Seats                         []seat
	Scan                          *challenge
	Deadline, Review, Version     int64
	Visible                       bool
	VC                            *credential
}
type memo struct {
	Digest string
	Until  int64
}
type state struct {
	Pilot            map[string]pilotBinding `json:",omitempty"`
	Marked           map[string]int64        `json:",omitempty"`
	Apps             map[string]*application
	Devices, Revoked map[string]int64
	Seen             map[string]memo
	Rates            map[string][]int64
	Version, Last    int64
}

var formalDID = regexp.MustCompile("^did:elix:z[a-z2-7]{51}[aq]$")
var fixtureDID = regexp.MustCompile("^did:example:")

func (e *engine) accepts(did string) bool {
	if e.issuer != "" {
		return formalDID.MatchString(did)
	}
	return fixtureDID.MatchString(did)
}
func (e *engine) issuerID() string {
	if e.issuer != "" {
		return e.issuer
	}
	return "did:example:isolated-issuer"
}

type engine struct {
	passportOnly               bool
	originalActive             func(string, string) bool
	reserve                    func(device, lease string, until int64) bool
	issuer                     string
	ready                      func() bool
	db                         *vault
	index                      []byte
	signer                     ed25519.PrivateKey
	clock                      func() time.Time
	lookup                     func(string) principal
	transferLookup             func(string) principal
	stopApply, stopIssue, hide bool
}

func (e *engine) key(kind, value string) string { return tag(e.index, kind, value) }
func (e *engine) lease(device, id string) string {
	return tag(e.index, "device-lease", device, id)
}

// Apps is also the lease ledger in the pilot. The caller updates the
// application deadline and seats under the same cv_vault row lock.
func (e *engine) holdInState(s *state, device, id string, until int64) bool {
	if !e.passportOnly {
		return e.hold(device, id, until)
	}
	if s.Devices[device] != 0 || until <= s.Last {
		return false
	}
	for _, app := range s.Apps {
		if app.Device == device && app.ID != id {
			return false
		}
	}
	return true
}
func (e *engine) hold(device, id string, until int64) bool {
	if e.reserve == nil {
		return e.issuer == ""
	}
	return e.reserve(device, e.lease(device, id), until)
}

func (e *engine) pair(a, b string) string {
	if a > b {
		a, b = b, a
	}
	return tag(e.index, "pair", a, b)
}
func (s *state) bump(a *application) { s.Version++; a.Version = s.Version }
func (s *state) end(k string, a *application, now int64, cool bool) {
	if a.VC != nil && a.VC.Until > now {
		s.Revoked[a.VC.Ref] = a.VC.Until
	}
	s.bump(a)
	if !cool {
		delete(s.Apps, k)
		return
	}
	a.Phase = "cooldown"
	a.Deadline = now + 30*day
	a.Scan = nil
	a.Visible = false
	a.VC = nil
	for i := range a.Seats {
		a.Seats[i].Human = humanGrant{}
		a.Seats[i].Receipt = ""
		a.Seats[i].Controller = ""
		a.Seats[i].Device = ""
	}
}
func (e *engine) sweep(s *state, now int64) {
	for k, t := range s.Devices {
		if t <= now {
			delete(s.Devices, k)
		}
	}
	for k, t := range s.Revoked {
		if t <= now {
			delete(s.Revoked, k)
		}
	}
	for k, m := range s.Seen {
		if m.Until <= now {
			delete(s.Seen, k)
		}
	}
	for k, times := range s.Rates {
		if len(times) == 0 || times[len(times)-1]+3600 <= now {
			delete(s.Rates, k)
		}
	}
	for k, a := range s.Apps {
		if now >= a.Deadline {
			s.end(k, a, now, false)
			continue
		}
		if a.Phase == "cooldown" {
			continue
		}
		if a.Scan != nil && a.Scan.Until <= now {
			a.Scan = nil
			s.bump(a)
		}
		h := e.lookup(k)
		if h.Level == "lv2" {
			s.end(k, a, now, false)
			continue
		}
		terminal := h.Level == "deleted" || h.Level == "revoked" || h.Level == "transferred" || h.Root != "" && e.key("seat", h.Root) != a.Root
		reviewUntil := now + 7*day
		pending := h.Level != "lv0" && h.Level != "lv1" || h.Root == ""
		for i := range a.Seats {
			w := &a.Seats[i]
			p := e.lookup(w.Controller)
			if e.passportOnly && !e.continuity(w, p, now) {
				terminal = true
				continue
			}
			switch {
			case p.Level == "expired" && p.Root != "" && e.key("seat", p.Root) == w.Subject:
				if p.expiredAt > 0 && p.expiredAt+7*day < reviewUntil {
					reviewUntil = p.expiredAt + 7*day
				}
				pending = true
			case p.Level == "unknown" || p.Level == "":
				pending = true
			case !p.strong() || e.key("seat", p.Root) != w.Subject:
				terminal = true
			}
		}
		if a.Phase == "pending" {
			if terminal || pending {
				s.end(k, a, now, false)
			}
			continue
		}
		if terminal || now >= reviewUntil || a.Review > 0 && now >= a.Review {
			s.end(k, a, now, true)
			continue
		}
		if pending && a.Phase == "active" {
			a.Phase = "review"
			a.Review = reviewUntil
			a.Visible = false
			s.bump(a)
		}
		if !pending && a.Phase == "review" {
			a.Phase = "active"
			a.Review = 0
			s.bump(a)
		}
	}
}
func (s *state) deviceFree(key string) bool {
	if s.Devices[key] != 0 {
		return false
	}
	for _, r := range s.Apps {
		if r.Device == key {
			return false
		}
	}
	return true
}
func (s *state) used(subject string) int {
	n := 0
	for _, a := range s.Apps {
		for _, w := range a.Seats {
			if w.Subject == subject {
				n++
			}
		}
	}
	return n
}
func (s *state) limit(key string, max int, now int64) bool {
	times := s.Rates[key]
	for len(times) > 0 && times[0]+3600 <= now {
		times = times[1:]
	}
	if len(times) >= max {
		return false
	}
	s.Rates[key] = append(times, now)
	return true
}
func (e *engine) me(s *state, k string, p principal) result {
	r := result{Version: s.Version, Phase: "none"}
	if a := s.Apps[k]; a != nil {
		r.Version = a.Version
		r.Phase = a.Phase
		r.Until = a.Deadline
		r.Public = a.Visible && !e.hide
		if a.Phase == "pending" {
			r.Progress = len(a.Seats)
			r.ID = a.ID
			if a.Scan != nil {
				r.ChallengeUntil = a.Scan.Until
				r.Scanned = a.Scan.Scanner != ""
				r.Code = a.Scan.Code
				r.QR = a.Scan.Token
			}
		}
		if a.Phase == "active" {
			if !e.validCredential(a.VC, p.DID, a.Deadline, s) {
				return result{Error: "verification_pending"}
			}
			r.Progress = 2
			r.VC = a.VC
		}
	}
	if p.Root != "" {
		r.Used = s.used(e.key("seat", p.Root))
	}
	for _, a := range s.Apps {
		for _, w := range a.Seats {
			if w.Controller == k && w.Receipt != "" {
				r.Receipts = append(r.Receipts, w.Receipt)
			}
		}
	}
	return r
}

// Never project a stale, revoked or incorrectly bound credential, even after restore.
func (e *engine) validCredential(vc *credential, did string, deadline int64, s *state) bool {
	if vc == nil || vc.Type != "CommunityAttestationCredential" || vc.Subject != did ||
		vc.Issuer != e.issuerID() || !opaqueFormat.MatchString(vc.Ref) || vc.From > s.Last ||
		vc.Until != deadline || vc.Until <= s.Last || vc.Until-vc.From != 180*day || s.Revoked[vc.Ref] != 0 {
		return false
	}
	doc := *vc
	doc.Proof = ""
	raw, _ := json.Marshal(doc)
	sig, err := enc.DecodeString(vc.Proof)
	return err == nil && ed25519.Verify(e.signer.Public().(ed25519.PublicKey), raw, sig)
}

func payload(c command, p principal) []byte {
	c.Signature = ""
	b, _ := json.Marshal([]any{"elix:cv:v1", p.DID, p.Device, c})
	return b
}
func (e *engine) run(ctx context.Context, k string, c command) result {
	var out result
	if len(e.index) != 32 || len(e.signer) != ed25519.PrivateKeySize {
		return result{Error: "verification_pending"}
	}
	err := e.db.update(ctx, nil, func(s *state) (err error) {
		defer func() {
			if e.ready != nil && !e.ready() {
				err = unavailable
			}
		}()
		now := e.clock().Unix()
		if now < s.Last {
			return unavailable
		}
		s.Last = now
		e.sweep(s, now)
		if c.Action == "tick" && k == "" {
			return nil
		}
		p := e.lookup(k)
		if !e.accepts(p.DID) || k != e.key("actor", p.DID) {
			out.Error = "cannot_complete"
			return nil
		}
		if b, ok := ctx.Value(grantKey{}).(binding); ok {
			if b.actor != k || b.action != c.Action || b.device != p.Device || now < b.issued || now >= b.expires || !p.Fresh || !p.Possession || !p.Integrity {
				out.Error = "cannot_complete"
				return nil
			}
		}
		if c.Action == "me" {
			out = e.me(s, k, p)
			return nil
		}
		sig, err := enc.DecodeString(c.Signature)
		if c.At > now || now-c.At >= 120 || err != nil || !p.Fresh || len(p.Key) != 32 || !ed25519.Verify(p.Key, payload(c, p), sig) || len(c.Intent) < 16 || len(c.Intent) > 128 {
			out.Error = "cannot_complete"
			return nil
		}
		id := tag(e.index, "intent", k, c.Intent)
		digest := e.key("request", string(payload(c, p)))
		if m, ok := s.Seen[id]; ok {
			if m.Digest != digest {
				out.Error = "cannot_complete"
				return nil
			}
			// Retry can return current own status, never resurrect expired QR or VC.
			out = e.me(s, k, p)

			if c.Action == "scan" {
				out = e.scanned(s, k, c.Target)
			}
			return nil
		}
		out = e.change(s, k, p, c, now)
		if out.Error == "" {
			s.Seen[id] = memo{digest, now + day}
		}
		return nil
	})
	if err != nil {
		return result{Error: "verification_pending"}
	}
	return out
}
func (e *engine) scanned(s *state, k, target string) result {
	for owner, a := range s.Apps {
		if q := a.Scan; q != nil && q.Token == target && q.Scanner == k {
			return result{Version: a.Version, Handle: e.lookup(owner).Handle, Code: q.Code, Until: q.Until}
		}
	}
	return result{Error: "challenge_expired"}
}
func (e *engine) change(s *state, k string, p principal, c command, now int64) result {
	denied := result{Error: "cannot_complete"}
	deviceErr := result{Error: "device_unavailable"}
	a := s.Apps[k]
	device := e.key("device", p.Device)
	subject := e.key("seat", p.Root)
	if c.Action == "withdraw" {
		for owner, app := range s.Apps {
			for _, w := range app.Seats {
				if w.Controller == k && w.Receipt == c.Target && w.Receipt != "" {
					s.end(owner, app, now, app.VC != nil)
					return e.me(s, k, p)
				}
			}
		}
		return denied
	}
	if c.Action == "scan" || c.Action == "confirm" {
		if !s.limit(e.key("scan-rate", k), 60, now) {
			return denied
		}
		for owner, app := range s.Apps {
			q := app.Scan
			if q == nil || q.Token != c.Target {
				continue
			}
			if !p.deviceOK() {
				return deviceErr
			}
			if c.Action == "scan" {
				if e.stopIssue || q.Scanner != "" || !p.strong() || owner == k || subject == app.Root || device == app.Device {
					return denied
				}
				for _, w := range app.Seats {
					if w.Device == device {
						return deviceErr
					}
					if w.Subject == subject {
						return denied
					}
				}
				q.Scanner = k
				q.Device = device
				s.bump(app)
				return e.scanned(s, k, c.Target)
			}
			if q.Scanner == "" || c.Version != app.Version || c.Code != q.Code {
				return denied
			}
			switch {
			case owner == k && device == app.Device:
				q.HolderOK = c.Accept
			case k == q.Scanner && q.Device == device && p.strong():
				q.WitnessOK = c.Accept
			default:
				return denied
			}
			if !c.Accept {
				app.Scan = nil
				s.bump(app)
				return e.me(s, k, p)
			}
			if !q.HolderOK || !q.WitnessOK {
				return e.me(s, k, p)
			}
			app.Scan = nil
			s.bump(app)
			if e.stopIssue {
				return denied
			}
			h, w := e.lookup(owner), e.lookup(q.Scanner)
			if q.Scanner == owner || w.DID == h.DID || w.Root == h.Root || h.Root == "" || e.key("seat", h.Root) != app.Root || (h.Level != "lv0" && h.Level != "lv1") || !w.strong() || !h.deviceOK() || !w.deviceOK() || e.key("device", h.Device) != app.Device || e.key("device", w.Device) != q.Device {
				return deviceErr
			}
			wk := e.key("seat", w.Root)
			if wk == app.Root {
				return denied
			}
			if s.used(wk) >= 10 {
				if q.Scanner == k {
					return result{Error: "quota_exhausted"}
				}
				return denied
			}
			if len(app.Seats) == 1 {
				first := app.Seats[0]
				if first.Device == "" || first.Device == q.Device {
					return deviceErr
				}
				prior := e.lookup(first.Controller)
				if first.Subject == wk || !prior.strong() || !prior.deviceOK() || first.Device != e.key("device", prior.Device) || first.Device == app.Device || e.key("seat", prior.Root) != first.Subject {
					return denied
				}
				pair := e.pair(first.Subject, wk)
				for _, other := range s.Apps {
					if other.Pair == pair {
						return denied
					}
				}
				if !e.holdInState(s, app.Device, app.ID, now+180*day) {
					return deviceErr
				}
				app.Seats[0].Device = "" // No witness device history after issuance.
				app.Pair = pair
				app.Phase = "active"
				app.Deadline = now + 180*day
				vc := credential{Type: "CommunityAttestationCredential", Issuer: e.issuerID(), Subject: h.DID, From: now, Until: app.Deadline, Ref: nonce()}
				raw, _ := json.Marshal(vc)
				vc.Proof = enc.EncodeToString(ed25519.Sign(e.signer, raw))
				app.VC = &vc
			}
			entry := seat{Human: w.human, Subject: wk, Controller: q.Scanner, Receipt: nonce()}
			if app.Phase == "pending" {
				entry.Device = q.Device
			}
			app.Seats = append(app.Seats, entry)
			return e.me(s, k, p)
		}
		return result{Error: "challenge_expired"}
	}
	if c.Action == "apply" {
		if e.stopApply || e.stopIssue || !c.Accept || p.Root == "" || (p.Level != "lv0" && p.Level != "lv1") || !s.limit(e.key("apply-rate", k), 6, now) {
			return denied
		}
		if a != nil && a.Phase == "cooldown" {
			return result{Error: "cooldown"}
		}
		if a != nil || c.Version != 0 {
			return denied
		}
		if !p.deviceOK() || !s.deviceFree(device) {
			return deviceErr
		}
		a = &application{ID: nonce(), Device: device, Root: subject, Phase: "pending", Deadline: now + day}
		if !e.holdInState(s, device, a.ID, a.Deadline) {
			return deviceErr
		}
		s.Apps[k] = a
		s.bump(a)
		return e.me(s, k, p)
	}
	if a == nil || c.Version != a.Version {
		return denied
	}
	switch c.Action {
	case "challenge":
		if a.Phase != "pending" || a.ID != c.Target || e.stopIssue || !p.deviceOK() || device != a.Device {
			return denied
		}
		token := nonce()
		sum := sha256.Sum256([]byte(nonce()))
		a.Scan = &challenge{Token: token, Code: fmt.Sprintf("%06d", binary.BigEndian.Uint32(sum[:4])%1000000), Until: min(now+120, a.Deadline)}
		s.bump(a)
	case "cancel":
		if a.Phase != "pending" || a.ID != c.Target {
			return denied
		}
		s.end(k, a, now, false)
	case "revoke":
		if a.VC == nil {
			return denied
		}
		s.end(k, a, now, true)
	case "visibility":
		if a.Phase != "active" || c.Public && e.hide {
			return denied
		}
		a.Visible = c.Public
		s.bump(a)
	case "lost":
		if a.Phase != "active" {
			return denied
		}
		s.end(k, a, now, true)
	case "transfer":
		if a.Phase != "active" || !p.deviceOK() || device != a.Device || !c.Accept {
			return deviceErr
		}
		// A transfer is indexed by its challenge, not by the actor.
		lookup := e.transferLookup
		if lookup == nil {
			lookup = e.lookup
		}
		next := lookup(e.key("transfer", c.Target))
		dest := e.key("device", next.Device)
		if !next.deviceOK() || !next.Fresh || next.DID != p.DID || !s.deviceFree(dest) {
			return deviceErr
		}
		if !e.holdInState(s, dest, a.ID, a.Deadline) {
			return deviceErr
		}
		s.Devices[a.Device] = now + 30*day
		a.Device = dest
		s.bump(a)
	default:
		return denied
	}
	return e.me(s, k, p)
}
