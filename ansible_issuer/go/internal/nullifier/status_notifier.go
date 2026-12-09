package nullifier

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

var ErrStatusSyncUnavailable = errors.New("qualification_status_sync_unavailable")

// StatusNotifier sends only the account, source and invalidation status to Core.
// Nullifier hashes and identity inputs never leave this service boundary.
type StatusNotifier func(context.Context, Binding, Status) error

func NewHTTPStatusNotifier(baseURL, token string) StatusNotifier {
	baseURL, token = strings.TrimRight(baseURL, "/"), strings.TrimSpace(token)
	u, err := url.Parse(baseURL)
	valid := err == nil && u.Host != "" && u.User == nil && u.RawQuery == "" && u.Fragment == "" &&
		(u.Scheme == "https" || (u.Scheme == "http" && (u.Hostname() == "127.0.0.1" || u.Hostname() == "localhost")))
	client := &http.Client{Timeout: 5 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	}}
	return func(ctx context.Context, binding Binding, status Status) error {
		if !valid || len(token) < 32 {
			return ErrStatusSyncUnavailable
		}
		body, _ := json.Marshal(map[string]string{
			"account_id": binding.AccountID, "source": string(binding.Source), "status": string(status),
		})
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, baseURL+"/api/v3/internal/verification/status", bytes.NewReader(body))
		if err != nil {
			return ErrStatusSyncUnavailable
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", "Bearer "+token)
		resp, err := client.Do(req)
		if err != nil {
			return ErrStatusSyncUnavailable
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			return ErrStatusSyncUnavailable
		}
		var ack struct {
			Accepted bool `json:"accepted"`
		}
		if json.NewDecoder(io.LimitReader(resp.Body, 4096)).Decode(&ack) != nil || !ack.Accepted {
			return ErrStatusSyncUnavailable
		}
		return nil
	}
}
