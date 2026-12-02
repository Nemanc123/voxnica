// Package gateway — долгоживущие WebSocket-соединения.
//
// Хаб хранит подписки «гильдия → сессии» и рассылает события. Важно, что
// подписка привязана к СЕССИИ, а не к соединению: пока клиент переподключается,
// события продолжают копиться в буфере сессии, и RESUME их догоняет.
package gateway

import (
	"context"
	"log/slog"
	"sync"

	"github.com/Nemanc123/voxnica/internal/chat"
)

const (
	OpDispatch       = 0
	OpHeartbeat      = 1
	OpIdentify       = 2
	OpResume         = 6
	OpInvalidSession = 9
	OpHello          = 10
	OpHeartbeatAck   = 11
)

// PermissionFilter проверяет, может ли пользователь видеть канал.
// Интерфейс, а не конкретный сервис: хаб не должен знать про БД.
type PermissionFilter interface {
	CanView(ctx context.Context, guildID, userID, channelID string) bool
}

// FriendIDsProvider отдаёт список друзей пользователя.
//
// Интерфейс, а не сервис: хаб не должен зависеть от пакета social, иначе
// получится цикл (social → store, gateway → social, social → gateway).
type FriendIDsProvider interface {
	FriendIDs(ctx context.Context, userID string) ([]string, error)
}

type Hub struct {
	mu      sync.RWMutex
	byGuild map[string]map[*Session]struct{}
	byUser  map[string]map[*Session]struct{}
	clients map[*Session]*Client // отсутствие = офлайн
	online  map[string]int       // userID → число активных соединений
	filter  PermissionFilter
	friends FriendIDsProvider
}

func NewHub() *Hub {
	return &Hub{
		byGuild: make(map[string]map[*Session]struct{}),
		byUser:  make(map[string]map[*Session]struct{}),
		clients: make(map[*Session]*Client),
		online:  make(map[string]int),
	}
}

// SetFilter включает проверку прав при рассылке. Без фильтра события
// получают все подписчики гильдии.
func (h *Hub) SetFilter(f PermissionFilter) {
	h.filter = f
}

// SetFriends включает рассылку присутствия друзьям. Без провайдера
// присутствие уходит только в гильдии, как раньше.
func (h *Hub) SetFriends(p FriendIDsProvider) {
	h.friends = p
}

// IsOnline сообщает, есть ли у пользователя хотя бы одно активное соединение.
func (h *Hub) IsOnline(userID string) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return h.online[userID] > 0
}

// NotifyFriendsPresence сообщает друзьям о смене статуса.
//
// Отдельный метод, потому что вызывается из двух мест: при подключении
// (handler) и при обрыве (client.readPump). Ошибки не возвращаем: статус —
// не критичное событие, соединение из-за него рвать нельзя.
func (h *Hub) NotifyFriendsPresence(ctx context.Context, userID, status string) {
	if h.friends == nil {
		return
	}

	ids, err := h.friends.FriendIDs(ctx, userID)
	if err != nil {
		slog.Warn("gateway: friend list for presence", "err", err, "user_id", userID)
		return
	}
	if len(ids) == 0 {
		return
	}

	h.PublishToUsers(ctx, ids, "PRESENCE_UPDATE", map[string]string{
		"user_id": userID,
		"status":  status,
	})
}

// Attach связывает сессию с активным соединением.
// Возвращает true, если пользователь только что появился в сети.
func (h *Hub) Attach(session *Session, client *Client) bool {
	h.mu.Lock()
	defer h.mu.Unlock()

	if session.revoked.Load() {
		return false
	}

	for _, guildID := range session.Guilds {
		if h.byGuild[guildID] == nil {
			h.byGuild[guildID] = make(map[*Session]struct{})
		}
		h.byGuild[guildID][session] = struct{}{}
	}
	if h.byUser[session.UserID] == nil {
		h.byUser[session.UserID] = make(map[*Session]struct{})
	}
	h.byUser[session.UserID][session] = struct{}{}

	// Повторный RESUME мог прийти на новое соединение, пока старое ещё
	// живо. Заменяем клиента, но не увеличиваем online второй раз.
	if previous, ok := h.clients[session]; ok {
		h.clients[session] = client
		if previous != client {
			previous.close()
		}
		return false
	}

	h.clients[session] = client
	becameOnline := h.online[session.UserID] == 0
	h.online[session.UserID]++
	return becameOnline
}

// IsAttached сообщает, есть ли у сессии активное соединение.
func (h *Hub) IsAttached(session *Session) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	_, ok := h.clients[session]
	return ok
}

// Detach отвязывает соединение, но оставляет сессию подписанной.
// Возвращает true, если это было последнее соединение пользователя.
//
// client обязателен: старое соединение после RESUME могло быть заменено
// новым и не должно снимать его при закрытии.
func (h *Hub) Detach(session *Session, client *Client) bool {
	h.mu.Lock()
	defer h.mu.Unlock()

	current, wasOnline := h.clients[session]
	if !wasOnline || current != client {
		return false
	}

	delete(h.clients, session)
	h.online[session.UserID]--
	if h.online[session.UserID] > 0 {
		return false
	}

	delete(h.online, session.UserID)
	return true
}

// RevokeSessions закрывает живые сокеты пользователя и снимает подписки.
// sessionID == "" — все сессии (logout-all, смена пароля).
func (h *Hub) RevokeSessions(userID, sessionID string) int {
	h.mu.Lock()
	var closed []*Client
	for session := range h.byUser[userID] {
		if sessionID != "" && session.AuthSessionID != sessionID {
			continue
		}
		session.revoked.Store(true)
		if client, ok := h.clients[session]; ok {
			closed = append(closed, client)
			delete(h.clients, session)
			h.online[userID]--
		}
		for _, guildID := range session.Guilds {
			if subscribers, ok := h.byGuild[guildID]; ok {
				delete(subscribers, session)
				if len(subscribers) == 0 {
					delete(h.byGuild, guildID)
				}
			}
		}
		delete(h.byUser[userID], session)
	}
	if h.online[userID] <= 0 {
		delete(h.online, userID)
	}
	h.mu.Unlock()

	for _, client := range closed {
		client.close()
	}
	return len(closed)
}

// Drop полностью убирает сессию (истекла или клиент вышел).
func (h *Hub) Drop(session *Session) {
	h.mu.Lock()
	defer h.mu.Unlock()

	if _, wasOnline := h.clients[session]; wasOnline {
		h.online[session.UserID]--
		if h.online[session.UserID] <= 0 {
			delete(h.online, session.UserID)
		}
	}

	delete(h.clients, session)
	for _, guildID := range session.Guilds {
		if subscribers, ok := h.byGuild[guildID]; ok {
			delete(subscribers, session)
			if len(subscribers) == 0 {
				delete(h.byGuild, guildID)
			}
		}
	}
	if subscribers, ok := h.byUser[session.UserID]; ok {
		delete(subscribers, session)
		if len(subscribers) == 0 {
			delete(h.byUser, session.UserID)
		}
	}
}

// Broadcast рассылает событие уровня гильдии — например, смену статуса.
// Привязки к каналу нет, поэтому фильтр по правам не применяется.
func (h *Hub) Broadcast(ctx context.Context, guildID, eventType string, data any) {
	h.Publish(ctx, guildID, chat.Event{Type: eventType, Data: data})
}

// OnlineUsers — кто из участников гильдии сейчас в сети.
func (h *Hub) OnlineUsers(guildID string) []string {
	h.mu.RLock()
	defer h.mu.RUnlock()

	seen := make(map[string]struct{})
	for session := range h.byGuild[guildID] {
		if _, online := h.clients[session]; online {
			seen[session.UserID] = struct{}{}
		}
	}

	out := make([]string, 0, len(seen))
	for userID := range seen {
		out = append(out, userID)
	}
	return out
}

// Publish реализует chat.Publisher.
//
// Событие записывается в буфер КАЖДОЙ подписанной сессии — даже если она
// сейчас без соединения. Именно это делает RESUME осмысленным.
func (h *Hub) Publish(ctx context.Context, guildID string, event chat.Event) {
	h.mu.RLock()
	sessions := make([]*Session, 0, len(h.byGuild[guildID]))
	for session := range h.byGuild[guildID] {
		sessions = append(sessions, session)
	}
	h.mu.RUnlock()

	for _, session := range sessions {
		if event.ChannelID != "" && h.filter != nil {
			if !h.filter.CanView(ctx, guildID, session.UserID, event.ChannelID) {
				continue
			}
		}

		payload, err := session.appendDispatch(event.Type, event.Data)
		if err != nil {
			continue
		}

		h.mu.RLock()
		client, online := h.clients[session]
		h.mu.RUnlock()

		if online && client != nil {
			client.push(payload)
		}
	}
}

// PublishToUsers доставляет событие личного канала конкретным пользователям.
//
// Фильтр прав здесь не нужен: получатели уже выбраны по channel_recipients,
// а сессия подписана на пользователя, а не на гильдию. Как и Publish, пишет
// в буфер каждой сессии — RESUME догонит событие после переподключения.
func (h *Hub) PublishToUsers(ctx context.Context, userIDs []string, eventType string, data any) {
	h.mu.RLock()
	sessions := make([]*Session, 0, len(userIDs))
	for _, userID := range userIDs {
		for session := range h.byUser[userID] {
			sessions = append(sessions, session)
		}
	}
	h.mu.RUnlock()

	for _, session := range sessions {
		payload, err := session.appendDispatch(eventType, data)
		if err != nil {
			continue
		}

		h.mu.RLock()
		client, online := h.clients[session]
		h.mu.RUnlock()

		if online && client != nil {
			client.push(payload)
		}
	}
}

// Online — сколько сессий гильдии сейчас с активным соединением.
func (h *Hub) Online(guildID string) int {
	h.mu.RLock()
	defer h.mu.RUnlock()

	count := 0
	for session := range h.byGuild[guildID] {
		if _, ok := h.clients[session]; ok {
			count++
		}
	}
	return count
}
