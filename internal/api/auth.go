package api

import (
	"log/slog"
	"net"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"

	"github.com/Nemanc123/voxnica/internal/auth"
	"github.com/Nemanc123/voxnica/internal/store"
)

// SessionRevoker закрывает живые WebSocket-сессии после logout/смены пароля.
type SessionRevoker interface {
	RevokeSessions(userID, sessionID string)
}

type AuthHandlers struct {
	svc             *auth.Service
	limiter         *rateLimiter
	registerLimiter *rateLimiter
	passwordLimiter *rateLimiter
	trusted         []*net.IPNet
	revoker         SessionRevoker
}

// SetSessionRevoker подключает gateway: logout должен рвать не только
// refresh-сессию, но и живой сокет. Вызывается из main после создания hub.
func (h *AuthHandlers) SetSessionRevoker(revoker SessionRevoker) {
	h.revoker = revoker
}

func (h *AuthHandlers) revokeSessions(userID, sessionID string) {
	if h.revoker != nil && userID != "" {
		h.revoker.RevokeSessions(userID, sessionID)
	}
}

// NewAuthHandlers принимает список доверенных прокси (CIDR или IP).
// Пустой список — X-Real-IP/X-Forwarded-For игнорируются: доверяем только
// реальному адресу соединения.
func NewAuthHandlers(svc *auth.Service, trustedProxies ...string) *AuthHandlers {
	// 5 попыток входа в минуту на IP — защита от перебора пароля.
	return &AuthHandlers{
		svc:             svc,
		limiter:         newRateLimiter(5, time.Minute),
		registerLimiter: newRateLimiter(5, time.Minute),
		passwordLimiter: newRateLimiter(5, time.Minute),
		trusted:         parseTrustedProxies(trustedProxies),
	}
}

func parseTrustedProxies(values []string) []*net.IPNet {
	out := make([]*net.IPNet, 0, len(values))
	for _, raw := range values {
		value := strings.TrimSpace(raw)
		if value == "" {
			continue
		}
		if strings.Contains(value, "/") {
			_, network, err := net.ParseCIDR(value)
			if err != nil {
				slog.Warn("invalid trusted proxy CIDR", "value", value, "err", err)
				continue
			}
			out = append(out, network)
			continue
		}

		ip := net.ParseIP(value)
		if ip == nil {
			slog.Warn("invalid trusted proxy IP", "value", value)
			continue
		}
		bits := 32
		if ip.To4() == nil {
			bits = 128
		}
		out = append(out, &net.IPNet{IP: ip, Mask: net.CIDRMask(bits, bits)})
	}
	return out
}

func (h *AuthHandlers) isTrustedProxy(ip net.IP) bool {
	for _, network := range h.trusted {
		if network.Contains(ip) {
			return true
		}
	}
	return false
}

type registerRequest struct {
	Username    string `json:"username"`
	Email       string `json:"email"`
	DisplayName string `json:"display_name"`
	Password    string `json:"password"`
}

type loginRequest struct {
	Login    string `json:"login"`
	Password string `json:"password"`
}

type refreshRequest struct {
	RefreshToken string `json:"refresh_token"`
}

type changePasswordRequest struct {
	CurrentPassword string `json:"current_password"`
	NewPassword     string `json:"new_password"`
}

type userResponse struct {
	ID          string  `json:"id"`
	Username    string  `json:"username"`
	DisplayName *string `json:"display_name,omitempty"`
	Email       *string `json:"email,omitempty"`
	Status      string  `json:"status"`
	CreatedAt   string  `json:"created_at"`
}

type authResponse struct {
	User         userResponse `json:"user"`
	AccessToken  string       `json:"access_token"`
	RefreshToken string       `json:"refresh_token"`
	TokenType    string       `json:"token_type"`
	ExpiresIn    int          `json:"expires_in"`
}

func toUserResponse(u store.User) userResponse {
	return userResponse{
		ID:          u.ID,
		Username:    u.Username,
		DisplayName: u.DisplayName,
		Email:       u.Email,
		Status:      u.Status,
		CreatedAt:   u.CreatedAt.UTC().Format(time.RFC3339),
	}
}

func toAuthResponse(res auth.Result) authResponse {
	return authResponse{
		User:         toUserResponse(res.User),
		AccessToken:  res.AccessToken,
		RefreshToken: res.RefreshToken,
		TokenType:    "Bearer",
		ExpiresIn:    int(time.Until(res.AccessExpiresAt).Seconds()),
	}
}

func (h *AuthHandlers) Register(w http.ResponseWriter, r *http.Request) {
	// Регистрация тоже считает argon2, поэтому ограничиваем её до разбора
	// тела: иначе бот может занять все hash-слоты мусорными запросами.
	if !h.registerLimiter.Allow(h.clientIP(r)) {
		w.Header().Set("Retry-After", "60")
		writeError(w, http.StatusTooManyRequests, "rate_limited", "слишком много регистраций, попробуйте через минуту")
		return
	}

	var req registerRequest
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "тело запроса должно быть JSON-объектом")
		return
	}

	res, err := h.svc.Register(r.Context(), auth.RegisterInput{
		Username:    req.Username,
		Email:       req.Email,
		DisplayName: req.DisplayName,
		Password:    req.Password,
		UserAgent:   r.UserAgent(),
		IP:          h.clientIP(r),
	})
	if err != nil {
		mapAuthError(w, err)
		return
	}

	writeJSON(w, http.StatusCreated, toAuthResponse(res))
}

func (h *AuthHandlers) Login(w http.ResponseWriter, r *http.Request) {
	if !h.limiter.Allow(h.clientIP(r)) {
		w.Header().Set("Retry-After", "60")
		writeError(w, http.StatusTooManyRequests, "rate_limited", "слишком много попыток входа, попробуйте через минуту")
		return
	}

	var req loginRequest
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "тело запроса должно быть JSON-объектом")
		return
	}

	res, err := h.svc.Login(r.Context(), req.Login, req.Password, r.UserAgent(), h.clientIP(r))
	if err != nil {
		mapAuthError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, toAuthResponse(res))
}

func (h *AuthHandlers) Refresh(w http.ResponseWriter, r *http.Request) {
	var req refreshRequest
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "тело запроса должно быть JSON-объектом")
		return
	}

	res, err := h.svc.Refresh(r.Context(), req.RefreshToken, r.UserAgent(), h.clientIP(r))
	if err != nil {
		mapAuthError(w, err)
		return
	}

	writeJSON(w, http.StatusOK, toAuthResponse(res))
}

func (h *AuthHandlers) Logout(w http.ResponseWriter, r *http.Request) {
	userID, _ := UserIDFrom(r.Context())
	sessionID, ok := SessionIDFrom(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized", "нет активной сессии")
		return
	}

	if err := h.svc.Logout(r.Context(), sessionID); err != nil {
		mapAuthError(w, err)
		return
	}
	h.revokeSessions(userID, sessionID)

	w.WriteHeader(http.StatusNoContent)
}

func (h *AuthHandlers) LogoutAll(w http.ResponseWriter, r *http.Request) {
	userID, ok := UserIDFrom(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized", "нет активной сессии")
		return
	}

	if err := h.svc.LogoutAll(r.Context(), userID); err != nil {
		mapAuthError(w, err)
		return
	}
	h.revokeSessions(userID, "")

	w.WriteHeader(http.StatusNoContent)
}

func (h *AuthHandlers) ChangePassword(w http.ResponseWriter, r *http.Request) {
	if !h.passwordLimiter.Allow(h.clientIP(r)) {
		w.Header().Set("Retry-After", "60")
		writeError(w, http.StatusTooManyRequests, "rate_limited", "слишком много попыток, попробуйте через минуту")
		return
	}

	userID, ok := UserIDFrom(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized", "нет активной сессии")
		return
	}

	var req changePasswordRequest
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "тело запроса должно быть JSON-объектом")
		return
	}

	if err := h.svc.ChangePassword(r.Context(), userID, req.CurrentPassword, req.NewPassword); err != nil {
		mapAuthError(w, err)
		return
	}
	h.revokeSessions(userID, "")

	w.WriteHeader(http.StatusNoContent)
}

type sessionResponse struct {
	ID         string `json:"id"`
	UserAgent  string `json:"user_agent"`
	IP         string `json:"ip"`
	CreatedAt  string `json:"created_at"`
	LastSeenAt string `json:"last_seen_at"`
	Current    bool   `json:"current"`
}

func (h *AuthHandlers) Sessions(w http.ResponseWriter, r *http.Request) {
	userID, ok := UserIDFrom(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized", "нет активной сессии")
		return
	}

	items, err := h.svc.Sessions(r.Context(), userID)
	if err != nil {
		mapAuthError(w, err)
		return
	}

	currentID, _ := SessionIDFrom(r.Context())
	out := make([]sessionResponse, 0, len(items))
	for _, item := range items {
		out = append(out, sessionResponse{
			ID:         item.ID,
			UserAgent:  item.UserAgent,
			IP:         item.IP,
			CreatedAt:  item.CreatedAt.UTC().Format(time.RFC3339),
			LastSeenAt: item.LastSeenAt.UTC().Format(time.RFC3339),
			Current:    item.ID == currentID,
		})
	}

	writeJSON(w, http.StatusOK, map[string]any{"sessions": out})
}

func (h *AuthHandlers) RevokeSession(w http.ResponseWriter, r *http.Request) {
	userID, ok := UserIDFrom(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized", "нет активной сессии")
		return
	}

	sessionID := chi.URLParam(r, "sessionID")
	if _, err := uuid.Parse(sessionID); err != nil {
		writeError(w, http.StatusBadRequest, "validation_error", "неверный идентификатор сессии")
		return
	}

	if err := h.svc.RevokeSession(r.Context(), userID, sessionID); err != nil {
		mapAuthError(w, err)
		return
	}
	h.revokeSessions(userID, sessionID)

	w.WriteHeader(http.StatusNoContent)
}

// clientIP возвращает адрес клиента.
//
// Заголовкам X-Real-IP/X-Forwarded-For доверяем только если соединение
// пришло от известного прокси: иначе клиент подделает заголовок и обойдёт
// лимит входа (P-20). Для nginx X-Real-IP — самый простой и однозначный
// вариант; X-Forwarded-For разбираем справа, пропуская доверенные прокси.
func (h *AuthHandlers) clientIP(r *http.Request) string {
	peer := remoteIP(r.RemoteAddr)
	if peer == nil {
		return ""
	}
	if !h.isTrustedProxy(peer) {
		return peer.String()
	}

	if raw := strings.TrimSpace(r.Header.Get("X-Real-IP")); raw != "" {
		if ip := net.ParseIP(raw); ip != nil {
			return ip.String()
		}
	}

	if raw := r.Header.Get("X-Forwarded-For"); raw != "" {
		parts := strings.Split(raw, ",")
		for i := len(parts) - 1; i >= 0; i-- {
			ip := net.ParseIP(strings.TrimSpace(parts[i]))
			if ip == nil || h.isTrustedProxy(ip) {
				continue
			}
			return ip.String()
		}
	}

	return peer.String()
}

func remoteIP(remoteAddr string) net.IP {
	host, _, err := net.SplitHostPort(remoteAddr)
	if err != nil {
		host = remoteAddr
	}
	host = strings.Trim(host, "[]")
	return net.ParseIP(host)
}

// bearerToken вытаскивает токен из заголовка. Пустая строка — заголовка нет.
func bearerToken(r *http.Request) string {
	header := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if len(header) <= len(prefix) || !strings.EqualFold(header[:len(prefix)], prefix) {
		return ""
	}
	return strings.TrimSpace(header[len(prefix):])
}
