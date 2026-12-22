package trustedchain

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/json"
	"io"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Pilot bindings live only inside the encrypted vault. A binding is not
// qualification evidence. Every decision re-reads both authoritative stores.
type pilotBinding struct {
	DID, Device string
	Until       int64
}
type passportAuthority struct {
	db        *vault
	index     []byte
	relay     [32]byte
	client    *http.Client
	statusURL string
}
type accountStatus struct {
	Nonce, Handle, Status string
	Hosted, Passport      bool
	Tier                  int
	Expires               time.Time
}

// The caller validates Cloud Run service identity before selecting the environment.
func NewPassportPilot(c Config, production bool) Authority {
	url := "https://ansible-relay-dev-un73ay33jq-de.a.run.app/api/v3/auth/community-status"
	if production {
		url = "https://ansible-relay-prod-un73ay33jq-de.a.run.app/api/v3/auth/community-status"
	}
	return &passportAuthority{statusURL: url, db: &vault{pool: c.Pool, key: c.VaultKey[:]}, index: c.IndexKey[:],
		client: &http.Client{Timeout: 3 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
}

// Only used by an explicit one-time provisioning revision. Never repair a
// missing row or overwrite a previously initialized vault.
func ProvisionPilot(ctx context.Context, pool *pgxpool.Pool) error {
	tx, err := pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if _, err = tx.Exec(ctx, "SELECT pg_advisory_xact_lock(752481420)"); err != nil {
		return err
	}
	var exists bool
	if err = tx.QueryRow(ctx, "SELECT to_regclass('verified_nullifiers.cv_vault') IS NOT NULL").Scan(&exists); err != nil {
		return err
	}
	if !exists {
		if _, err = tx.Exec(ctx, Schema); err != nil {
			return err
		}
		if _, err = tx.Exec(ctx, "INSERT INTO verified_nullifiers.cv_vault VALUES(true,0,'')"); err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}

func (a *passportAuthority) status(ctx context.Context, did string) (accountStatus, error) {
	var st accountStatus
	n := nonce()
	raw, _ := json.Marshal([]any{"elix:cv:account:v1", did, time.Now().Unix(), n})
	mac := hmac.New(sha256.New, a.relay[:])
	mac.Write(raw)
	req, err := http.NewRequestWithContext(ctx, "POST", a.statusURL, nil)
	if err != nil {
		return st, unavailable
	}
	req.Header.Set("Authorization", "Bearer "+enc.EncodeToString(raw)+"."+enc.EncodeToString(mac.Sum(nil)))
	res, err := a.client.Do(req)
	if err != nil {
		return st, unavailable
	}
	defer res.Body.Close()
	if res.StatusCode != 200 || json.NewDecoder(io.LimitReader(res.Body, 2048)).Decode(&st) != nil || st.Nonce != n {
		return st, unavailable
	}
	return st, nil
}

func (a *passportAuthority) snapshot(ctx context.Context) (state, error) {
	var r envelope
	if a.db.pool.QueryRow(ctx, "SELECT generation,payload FROM verified_nullifiers.cv_vault WHERE singleton").Scan(&r.Generation, &r.Payload) != nil {
		return state{}, unavailable
	}
	return decode(r, a.db.key)
}

func (a *passportAuthority) recognized(ctx context.Context, key string) bool {
	s, err := a.snapshot(ctx)
	return err == nil && s.Marked[key] > time.Now().Unix()
}
func (a *passportAuthority) mark(ctx context.Context, key string) error {
	return a.db.update(ctx, nil, func(s *state) error {
		if s.Marked == nil {
			s.Marked = map[string]int64{}
		}
		s.Marked[key] = time.Now().Unix() + 212*day
		return nil
	})
}

// The only caller is the mobile gateway after session MAC, replay and
// installation signature verification. No private ticket socket in this mode.
func (a *passportAuthority) Authenticate(ctx context.Context, proof []byte, action string) (string, string, error) {
	var f []string
	if json.Unmarshal(proof, &f) != nil || len(f) != 6 || f[0] != "elix:cv:binding:v1" || !formalDID.MatchString(f[1]) || f[2] != "ios" || !opaqueFormat.MatchString(f[3]) || f[4] != action || !opaqueFormat.MatchString(f[5]) || action == "transfer" || action == "visibility" {
		return "", "", unavailable
	}
	k := tag(a.index, "actor", f[1])
	err := a.db.update(ctx, nil, func(s *state) error {
		now := time.Now().Unix()
		if s.Pilot == nil {
			s.Pilot = map[string]pilotBinding{}
		}
		// Only active dependencies retain the DID for revalidation. Keep
		// installation keys for live tickets and pending comparisons only.
		needed := map[string]bool{}
		pending := map[string]bool{}
		for owner, app := range s.Apps {
			if app.Phase == "cooldown" || app.Deadline <= now {
				continue
			}
			needed[owner] = true
			if app.Phase == "pending" {
				pending[owner] = true
			}
			for _, seat := range app.Seats {
				needed[seat.Controller] = true
				if app.Phase == "pending" {
					pending[seat.Controller] = true
				}
			}
		}
		for id, b := range s.Pilot {
			if b.Until > now {
				continue
			}
			if !needed[id] {
				delete(s.Pilot, id)
			} else if !pending[id] {
				b.Device = ""
				s.Pilot[id] = b
			}
		}
		for id, t := range s.Marked {
			if t <= now {
				delete(s.Marked, id)
			}
		}
		b := s.Pilot[k]
		// Never replace an occupied installation via a new enrollment. Recovery
		// operations can still authenticate from another installation.
		if app := s.Apps[k]; app != nil && app.Device != tag(a.index, "device", f[3]) && (action == "apply" || action == "challenge" || action == "confirm") {
			return unavailable
		}
		b.DID = f[1]
		b.Device = f[3]
		b.Until = now + 180
		s.Pilot[k] = b
		return nil
	})
	return f[1], "ios", err
}

func (a *passportAuthority) Resolve(ctx context.Context, k string) (principal, evidence, error) {
	s, err := a.snapshot(ctx)
	if err != nil {
		return principal{}, evidence{}, err
	}
	b := s.Pilot[k]
	if !formalDID.MatchString(b.DID) || tag(a.index, "actor", b.DID) != k {
		return principal{}, evidence{}, unavailable
	}
	st, err := a.status(ctx, b.DID)
	if err != nil {
		return principal{}, evidence{}, err
	}
	key, err := enc.DecodeString(b.Device)
	if err != nil {
		return principal{}, evidence{}, unavailable
	}
	p := principal{DID: b.DID, Device: b.Device, Key: key, Handle: st.Handle, Integrity: true, Fresh: true, Possession: true, Level: "deleted", Recall: s.Marked[tag(a.index, "device", b.Device)] > time.Now().Unix()}
	if b.Device == "" {
		p.Fresh = false
		p.Integrity = false
		p.Possession = false
	}
	v := evidence{Account: b.DID, ValidUntil: st.Expires}
	if !st.Hosted {
		return p, v, nil
	}
	rows, err := a.db.pool.Query(ctx, "SELECT nullifier_hash,source FROM public.verified_nullifiers WHERE account_id=$1 AND tier=2 LIMIT 2", b.DID)
	if err != nil {
		return p, v, err
	}
	defer rows.Close()
	count := 0
	for rows.Next() {
		count++
		if rows.Scan(&v.Hash, &p.Source) != nil {
			return p, v, unavailable
		}
	}
	if rows.Err() != nil {
		return p, v, unavailable
	}
	p.Level = "revoked"
	if count == 0 && !st.Passport && (st.Tier == 0 || st.Tier == 1) {
		p.Root = tag(a.index, "applicant", b.DID)
		p.Level = "lv0"
		if st.Tier == 1 {
			p.Level = "lv1"
		}
	} else if count == 1 && p.Source == "passport_nfc" && st.Passport && st.Status == "active" && !st.Expires.IsZero() && (st.Tier == 2 || !time.Now().Before(st.Expires)) {
		// A tier or a document binding alone cannot identify the credential.
		// Ambiguous matches and grants issued before the metadata migration fail closed.
		var active bool
		var issued time.Time
		var count int
		err := a.db.pool.QueryRow(ctx, `SELECT count(*), coalesce(min(credential_id),''), coalesce(min(passport_human_from),to_timestamp(0)),coalesce(bool_and(status=0),false)
            FROM public.personhood_bindings WHERE holder_did=$1 AND passport_human_until=$2 AND passport_human_from IS NOT NULL`, b.DID, st.Expires).Scan(&count, &p.human.ID, &issued, &active)
		if err != nil {
			return principal{}, evidence{}, unavailable
		}
		if count != 1 || !active || p.human.ID == "" || issued.After(time.Now()) || !issued.Before(st.Expires) {
			return p, v, nil
		}
		p.human.From = issued.Unix()
		p.human.Until = st.Expires.Unix()
		p.Root = tag(a.index, "passport-seat", v.Hash)
		p.Level = "lv2"
		p.Recall = true
	}
	return p, v, nil
}

// Probe with the public issuer identifier, never a tester account.
func (s *Service) CheckPilot(ctx context.Context) error {
	a, ok := s.auth.(*passportAuthority)
	if !ok {
		return unavailable
	}
	if _, err := a.snapshot(ctx); err != nil {
		return err
	}
	if _, err := a.db.pool.Exec(ctx, "SELECT nullifier_hash,source FROM public.verified_nullifiers WHERE account_id=$1 AND tier=2 LIMIT 0", s.policy.engine.issuer); err != nil {
		return err
	}
	if _, err := a.db.pool.Exec(ctx, "SELECT passport_human_from,passport_human_until,status FROM public.personhood_bindings LIMIT 0"); err != nil {
		return err
	}
	_, err := a.status(ctx, s.policy.engine.issuer)
	return err
}
