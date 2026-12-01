package api

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestMessagePostRateLimit(t *testing.T) {
	h := NewMessageHandlers(nil)
	ctx := context.WithValue(context.Background(), ctxUserID, "user-1")

	for i := 0; i < 5; i++ {
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodPost, "/api/v1/channels/c/messages", strings.NewReader("{"))
		req = req.WithContext(ctx)
		h.Create(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("попытка %d: код %d, ожидали 400", i+1, rec.Code)
		}
	}

	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/channels/c/messages", strings.NewReader("{"))
	req = req.WithContext(ctx)
	h.Create(rec, req)
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("шестая попытка: код %d, ожидали 429", rec.Code)
	}
}
