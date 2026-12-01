package api

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestRegisterRateLimit(t *testing.T) {
	h := NewAuthHandlers(nil)

	for i := 0; i < 5; i++ {
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodPost, "/api/v1/auth/register", strings.NewReader("{"))
		req.RemoteAddr = "203.0.113.5:1234"
		h.Register(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("попытка %d: код %d, ожидали 400", i+1, rec.Code)
		}
	}

	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/auth/register", strings.NewReader("{"))
	req.RemoteAddr = "203.0.113.5:1234"
	h.Register(rec, req)
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("шестая попытка: код %d, ожидали 429", rec.Code)
	}
	if rec.Header().Get("Retry-After") == "" {
		t.Fatal("нет Retry-After")
	}

	// Другой IP не должен быть заблокирован.
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/auth/register", strings.NewReader("{"))
	req.RemoteAddr = "203.0.113.6:1234"
	h.Register(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("другой IP: код %d, ожидали 400", rec.Code)
	}
}
