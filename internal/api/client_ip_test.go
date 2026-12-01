package api

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestClientIPTrustedProxy(t *testing.T) {
	h := NewAuthHandlers(nil, "10.0.0.0/8", "2001:db8::/32")

	tests := []struct {
		name       string
		remoteAddr string
		realIP     string
		forwarded  string
		want       string
	}{
		{
			name:       "trusted proxy uses X-Real-IP",
			remoteAddr: "10.1.2.3:1234",
			realIP:     "203.0.113.5",
			want:       "203.0.113.5",
		},
		{
			name:       "untrusted peer cannot spoof X-Real-IP",
			remoteAddr: "198.51.100.7:1234",
			realIP:     "203.0.113.5",
			want:       "198.51.100.7",
		},
		{
			name:       "untrusted peer cannot spoof X-Forwarded-For",
			remoteAddr: "198.51.100.7:1234",
			forwarded:  "203.0.113.5",
			want:       "198.51.100.7",
		},
		{
			name:       "trusted proxy falls back to forwarded chain",
			remoteAddr: "10.1.2.3:1234",
			forwarded:  "203.0.113.5, 10.1.2.3",
			want:       "203.0.113.5",
		},
		{
			name:       "invalid X-Real-IP falls back to X-Forwarded-For",
			remoteAddr: "10.1.2.3:1234",
			realIP:     "not-an-ip",
			forwarded:  "203.0.113.5",
			want:       "203.0.113.5",
		},
		{
			name:       "trusted proxy without headers returns peer",
			remoteAddr: "10.1.2.3:1234",
			want:       "10.1.2.3",
		},
		{
			name:       "IPv6 trusted proxy",
			remoteAddr: "[2001:db8::1]:1234",
			realIP:     "2001:db8::2",
			want:       "2001:db8::2",
		},
		{
			name:       "broken RemoteAddr returns empty",
			remoteAddr: "not-an-address",
			realIP:     "203.0.113.5",
			want:       "",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			r := httptest.NewRequest(http.MethodGet, "/", nil)
			r.RemoteAddr = tc.remoteAddr
			if tc.realIP != "" {
				r.Header.Set("X-Real-IP", tc.realIP)
			}
			if tc.forwarded != "" {
				r.Header.Set("X-Forwarded-For", tc.forwarded)
			}

			if got := h.clientIP(r); got != tc.want {
				t.Fatalf("clientIP = %q, want %q", got, tc.want)
			}
		})
	}
}

func TestClientIPWithoutTrustedProxies(t *testing.T) {
	h := NewAuthHandlers(nil)
	r := httptest.NewRequest(http.MethodGet, "/", nil)
	r.RemoteAddr = "10.1.2.3:1234"
	r.Header.Set("X-Real-IP", "203.0.113.5")

	if got := h.clientIP(r); got != "10.1.2.3" {
		t.Fatalf("clientIP = %q, want 10.1.2.3", got)
	}
}
