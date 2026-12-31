package nullifier

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"fmt"
	"math/big"
	"regexp"
	"strings"
	"sync"
	"time"
)

var (
	ErrInvalidPhoneNumber  = errors.New("invalid_phone_number")
	ErrVoIPCarrierBlocked  = errors.New("voip_carrier_blocked")
	ErrSMSChallengeInvalid = errors.New("sms_challenge_invalid")
	ErrSMSChallengeExpired = errors.New("sms_challenge_expired")
	ErrSMSCodeMismatch     = errors.New("sms_code_mismatch")
	ErrSMSTooManyAttempts  = errors.New("sms_too_many_attempts")
	ErrSMSProviderFailed   = errors.New("sms_provider_unavailable")
	ErrSMSUnavailable      = errors.New("sms_unavailable")
)

var e164Regex = regexp.MustCompile(`^\+[1-9][0-9]{7,14}$`)

type CarrierLineType string

const (
	LineTypeMobile     CarrierLineType = "mobile"
	LineTypeVoIP       CarrierLineType = "voip"
	LineTypeVirtual    CarrierLineType = "virtual"
	LineTypeLandline   CarrierLineType = "landline"
	LineTypeDisposable CarrierLineType = "prepaid_disposable"
	LineTypeUnknown    CarrierLineType = "unknown"
)

type CarrierInfo struct {
	LineType    CarrierLineType
	CarrierName string
	CountryCode string
}

// CarrierLookup inspects a phone number's telecom carrier type to block VoIP
// and disposable SMS-farm numbers before sending OTPs.
type CarrierLookup interface {
	Lookup(ctx context.Context, e164Phone string) (CarrierInfo, error)
}

// SMSSender dispatches a 6-digit OTP to a mobile carrier number. Raw phone
// numbers must never be logged by implementations.
type SMSSender interface {
	SendOTP(ctx context.Context, e164Phone string, code string) error
}

// DefaultCarrierPolicy blocks known VoIP / virtual prefixes and allows mobile
// numbers when no external carrier lookup API (e.g. Twilio Lookup) is wired.
type DefaultCarrierPolicy struct {
	BlockedPrefixes []string
}

func (p DefaultCarrierPolicy) Lookup(_ context.Context, e164Phone string) (CarrierInfo, error) {
	// Block Taiwan VoIP prefixes (+88670...) and any configured virtual ranges.
	blocked := append([]string{"+88670"}, p.BlockedPrefixes...)
	for _, prefix := range blocked {
		if prefix != "" && strings.HasPrefix(e164Phone, prefix) {
			return CarrierInfo{LineType: LineTypeVoIP}, nil
		}
	}
	return CarrierInfo{LineType: LineTypeMobile}, nil
}

// NormalizePhone normalizes Taiwan local mobile numbers (09xxxxxxxx -> +8869xxxxxxxx)
// and validates strict E.164 format.
func NormalizePhone(raw string) (string, error) {
	cleaned := strings.Map(func(r rune) rune {
		if (r >= '0' && r <= '9') || r == '+' {
			return r
		}
		return -1
	}, strings.TrimSpace(raw))

	if strings.HasPrefix(cleaned, "09") && len(cleaned) == 10 {
		cleaned = "+886" + cleaned[1:]
	}
	if !e164Regex.MatchString(cleaned) {
		return "", ErrInvalidPhoneNumber
	}
	return cleaned, nil
}

type smsChallenge struct {
	challengeID     string
	accountID       string
	nullifierHashes []string // ONLY hashed nullifiers — NEVER store raw phone!
	code            string
	attempts        int
	expiresAt       time.Time
	consumed        bool
}

type SMSStartResult struct {
	ChallengeID string    `json:"challenge_id"`
	ExpiresAt   time.Time `json:"expires_at"`
	DebugCode   string    `json:"debug_code,omitempty"`
}

// SMSService orchestrates Lv.1 carrier SMS OTP verification with VoIP blocking
// and zero plaintext phone storage.
type SMSService struct {
	engine      *Engine
	lookup      CarrierLookup
	sender      SMSSender
	ttl         time.Duration
	maxAttempts int
	exposeDebug bool
	now         func() time.Time

	mu         sync.Mutex
	challenges map[string]*smsChallenge
}

func NewSMSService(engine *Engine, lookup CarrierLookup, sender SMSSender, exposeDebug bool) *SMSService {
	if lookup == nil {
		lookup = DefaultCarrierPolicy{}
	}
	return &SMSService{
		engine:      engine,
		lookup:      lookup,
		sender:      sender,
		ttl:         5 * time.Minute,
		maxAttempts: 5,
		exposeDebug: exposeDebug,
		now:         func() time.Time { return time.Now().UTC() },
		challenges:  make(map[string]*smsChallenge),
	}
}

// Available reports whether SMS verification can run. MOCK_MODE development
// keeps returning debug codes without a sender.
func (s *SMSService) Available() bool {
	return s != nil && (s.sender != nil || s.exposeDebug)
}

func (s *SMSService) Start(ctx context.Context, accountID, rawPhone string) (SMSStartResult, error) {
	if !s.Available() {
		return SMSStartResult{}, ErrSMSUnavailable
	}
	accountID = strings.TrimSpace(accountID)
	if accountID == "" {
		return SMSStartResult{}, ErrInvalidInput
	}

	e164, err := NormalizePhone(rawPhone)
	if err != nil {
		return SMSStartResult{}, err
	}
	phoneBytes := []byte(e164)
	defer clear(phoneBytes)

	info, err := s.lookup.Lookup(ctx, e164)
	if err != nil {
		return SMSStartResult{}, fmt.Errorf("%w: %v", ErrSMSProviderFailed, err)
	}
	if info.LineType != LineTypeMobile {
		return SMSStartResult{}, ErrVoIPCarrierBlocked
	}

	hashes := s.engine.ComputeAllNullifiers(SourceSMSOTP, e164)
	code, err := generateSixDigitCode()
	if err != nil {
		return SMSStartResult{}, err
	}

	if s.sender != nil {
		if err := s.sender.SendOTP(ctx, e164, code); err != nil {
			return SMSStartResult{}, fmt.Errorf("%w: %v", ErrSMSProviderFailed, err)
		}
	}

	challengeID := "sms_" + randomHex(12)
	expiresAt := s.now().Add(s.ttl)

	s.mu.Lock()
	s.challenges[challengeID] = &smsChallenge{
		challengeID:     challengeID,
		accountID:       accountID,
		nullifierHashes: hashes,
		code:            code,
		expiresAt:       expiresAt,
	}
	s.mu.Unlock()

	res := SMSStartResult{
		ChallengeID: challengeID,
		ExpiresAt:   expiresAt,
	}
	if s.exposeDebug {
		res.DebugCode = code
	}
	return res, nil
}

func (s *SMSService) Complete(ctx context.Context, challengeID, accountID, code string, allowTransfer bool) (BindResult, error) {
	if !s.Available() {
		return BindResult{}, ErrSMSUnavailable
	}
	s.mu.Lock()
	ch, ok := s.challenges[strings.TrimSpace(challengeID)]
	if !ok || ch.consumed || ch.accountID != strings.TrimSpace(accountID) {
		s.mu.Unlock()
		return BindResult{}, ErrSMSChallengeInvalid
	}
	if s.now().After(ch.expiresAt) {
		delete(s.challenges, ch.challengeID)
		s.mu.Unlock()
		return BindResult{}, ErrSMSChallengeExpired
	}
	if ch.attempts >= s.maxAttempts {
		delete(s.challenges, ch.challengeID)
		s.mu.Unlock()
		return BindResult{}, ErrSMSTooManyAttempts
	}
	ch.attempts++
	if subtle.ConstantTimeCompare([]byte(strings.TrimSpace(code)), []byte(ch.code)) != 1 {
		s.mu.Unlock()
		return BindResult{}, ErrSMSCodeMismatch
	}
	hashes := ch.nullifierHashes
	ch.consumed = true
	delete(s.challenges, ch.challengeID)
	s.mu.Unlock()

	return s.engine.BindHashes(ctx, SourceSMSOTP, TierLv1SMS, hashes, accountID, allowTransfer)
}

func generateSixDigitCode() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", n.Int64()), nil
}

func randomHex(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}
