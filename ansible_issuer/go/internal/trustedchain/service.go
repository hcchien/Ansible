package trustedchain

import (
	"context"
	"crypto/ed25519"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/trisaura/ansible_issuer/internal/nullifier"
)

// Authority runs inside the isolated Issuer. Authenticate consumes a fresh
// session proof bound to action. Resolve must verify the current DID/key,
// device and canonical subject from trusted records, including transfers.
type Subject = principal
type Evidence = evidence
type Grant = grant
type Authority interface {
	Authenticate(ctx context.Context, proof []byte, action string) (did, platform string, err error)
	Resolve(ctx context.Context, opaqueIndex string) (Subject, Evidence, error)
}
type Config struct {
	Pool                                                     *pgxpool.Pool
	Authority                                                Authority
	Issuer                                                   string
	VaultKey, TicketKey, IndexKey, SigningSeed               [32]byte
	IOSApproved, AndroidApproved, StopApply, StopIssue, Hide bool
}
type Service struct {
	mobile  *mobileGateway
	auth    Authority
	policy  exchange
	tickets ticketStore
}

func NewService(c Config) (*Service, error) {
	seen := map[[32]byte]bool{{}: true}
	for _, key := range [][32]byte{c.VaultKey, c.TicketKey, c.IndexKey, c.SigningSeed} {
		if seen[key] {
			return nil, unavailable
		}
		seen[key] = true
	}
	if c.Pool == nil || c.Authority == nil || !formalDID.MatchString(c.Issuer) {
		return nil, unavailable
	}
	e := &engine{
		issuer: c.Issuer, db: &vault{pool: c.Pool, key: c.VaultKey[:]},
		index: c.IndexKey[:], signer: ed25519.NewKeyFromSeed(c.SigningSeed[:]),
		clock: time.Now, stopApply: c.StopApply, stopIssue: c.StopIssue, hide: c.Hide,
	}
	x := exchange{engine: e, iosApproved: c.IOSApproved, androidApproved: c.AndroidApproved, directory: directory{store: nullifier.NewPostgresStore(c.Pool)}}
	t := ticketStore{pool: c.Pool, key: c.TicketKey, clock: e.clock, policy: x}
	x.redeem = t.take
	return &Service{auth: c.Authority, policy: x, tickets: t}, nil
}

// Ticket is internal only. Deliver keys over the authenticated private channel.
func (s *Service) Ticket(ctx context.Context, proof []byte, action string) ([32]byte, Grant, error) {
	did, platform, err := s.auth.Authenticate(ctx, proof, action)
	e := s.policy.engine
	if err != nil || !e.accepts(did) {
		return [32]byte{}, Grant{}, unavailable
	}
	key := e.key("actor", did)
	p, _, err := s.auth.Resolve(ctx, key)
	if err != nil || p.DID != did || !p.Fresh || !p.Possession || !p.Integrity || len(p.Key) != ed25519.PublicKeySize {
		return [32]byte{}, Grant{}, unavailable
	}
	return s.tickets.issue(ctx, key, p.Device, platform, action)
}

func (s *Service) scoped(ctx context.Context) exchange {
	x := s.policy
	e := *x.engine
	_, e.passportOnly = s.auth.(*passportAuthority)
	ok := true
	if a, pilot := s.auth.(*passportAuthority); pilot {
		e.originalActive = func(id, did string) bool {
			var active bool
			if err := a.db.pool.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM public.personhood_bindings WHERE credential_id=$1 AND holder_did=$2 AND passport_human_until IS NOT NULL AND status=0)`, id, did).Scan(&active); err != nil {
				ok = false
			}
			return active
		}
	}
	e.ready = func() bool { return ok }
	if provider, has := s.auth.(interface {
		Reserve(context.Context, string, string, int64) bool
	}); has {
		e.reserve = func(device, lease string, until int64) bool {
			return ok && provider.Reserve(ctx, device, lease, until)
		}
	}
	store := x.directory.store
	resolve := func(k string) principal {
		p, v, err := s.auth.Resolve(ctx, k)
		if err != nil || !e.accepts(p.DID) || (len(p.Key) != ed25519.PublicKeySize && !(e.passportOnly && p.Device == "" && !p.Fresh)) {
			ok = false
			return principal{}
		}
		if (p.Level == "lv0" || p.Level == "lv1") && (p.Root == "" || (!e.passportOnly && (!v.CrossSource || !e.clock().Before(v.ValidUntil)))) {
			ok = false
			return principal{}
		}
		if p.Level == "expired" {
			if v.ValidUntil.IsZero() || e.clock().Before(v.ValidUntil) {
				ok = false
				return principal{}
			}
			p.expiredAt = v.ValidUntil.Unix()
		}
		if p.Level == "lv2" {
			if e.passportOnly {
				p = qualifyBinding(ctx, store, p, v, e.clock(), p.Source == "passport_nfc" && p.DID == v.Account)
			} else {
				p = qualify(ctx, store, p, v, e.clock())
			}
			if p.Level == "unknown" {
				ok = false
			}
		}
		return p
	}
	e.transferLookup = resolve
	e.lookup = func(k string) principal {
		p := resolve(k)
		if k != e.key("actor", p.DID) {
			ok = false
			return principal{}
		}
		return p
	}
	// Qualification already runs together with the corresponding resolution.
	x.directory = directory{}
	x.engine = &e
	return x
}

func (s *Service) Status(ctx context.Context, did, challenge string) ([]byte, []byte, error) {
	return s.scoped(ctx).engine.status(ctx, did, challenge)
}
func Register(mux *http.ServeMux, s *Service) {
	mux.HandleFunc(exchangePath, func(w http.ResponseWriter, r *http.Request) {
		if s == nil {
			w.Header().Set("Cache-Control", "private, no-store")
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		s.exchangeHTTP(w, r)
	})
}
