package gateway

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"sync"
	"sync/atomic"
	"time"
)

const (
	// sessionTTL — сколько сессия живёт после обрыва соединения.
	// Клиент за это время должен успеть переподключиться и прислать RESUME.
	sessionTTL = 5 * time.Minute

	// maxBuffer — сколько последних событий храним для догона.
	// При переполнении старое вытесняется, а клиент с более старым seq
	// получит INVALID_SESSION и перезагрузит состояние.
	maxBuffer = 256
)

// Session живёт дольше соединения: она и есть то, что позволяет
// восстановиться после обрыва.
type Session struct {
	ID            string
	AuthSessionID string // id refresh-сессии из access-токена; по нему logout закрывает сокет
	UserID        string
	Guilds        []string
	ExpiresAt     time.Time

	seq     atomic.Int64
	revoked atomic.Bool

	// resumeMu сериализует выдачу READY/RESUMED с Attach и публикациями:
	// событие не должно получить seq между снимком буфера и Attach.
	resumeMu sync.Mutex

	mu       sync.Mutex
	buffer   [][]byte // готовые кадры DISPATCH
	firstSeq int64    // номер первого события в буфере
}

func newSessionID() string {
	buf := make([]byte, 16)
	if _, err := rand.Read(buf); err != nil {
		return "session"
	}
	return hex.EncodeToString(buf)
}

func (s *Session) nextSeq() int64 { return s.seq.Add(1) }

// appendDispatch присваивает событию номер, кодирует его, кладёт в буфер
// и возвращает готовый кадр. Вызывается и для онлайн-, и для офлайн-сессий.
func (s *Session) appendDispatch(eventType string, data any) ([]byte, error) {
	s.resumeMu.Lock()
	defer s.resumeMu.Unlock()
	return s.appendDispatchLocked(eventType, data)
}

// appendDispatchLocked — то же, но resumeMu уже удерживается вызывающим
// (READY/RESUMED в обработчике рукопожатия).
func (s *Session) appendDispatchLocked(eventType string, data any) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	seq := s.seq.Add(1)
	payload, err := json.Marshal(envelope{
		Op: OpDispatch,
		T:  eventType,
		S:  seq,
		D:  data,
	})
	if err != nil {
		return nil, err
	}

	s.recordLocked(seq, payload)
	return payload, nil
}

// record сохраняет кадр для возможного догона.
func (s *Session) record(seq int64, payload []byte) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.recordLocked(seq, payload)
}

func (s *Session) recordLocked(seq int64, payload []byte) {
	if len(s.buffer) == 0 {
		s.firstSeq = seq
	}

	s.buffer = append(s.buffer, payload)
	if len(s.buffer) > maxBuffer {
		s.buffer = s.buffer[1:]
		s.firstSeq++
	}
}

// eventsAfter возвращает кадры с номером больше seq.
// ok == false означает дыру: запрошенный seq старше буфера,
// догнать нельзя, нужен полный IDENTIFY.
func (s *Session) eventsAfter(seq int64) ([][]byte, bool) {
	s.resumeMu.Lock()
	defer s.resumeMu.Unlock()
	return s.eventsAfterLocked(seq)
}

// eventsAfterLocked — то же, но resumeMu уже удерживается вызывающим.
func (s *Session) eventsAfterLocked(seq int64) ([][]byte, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if len(s.buffer) == 0 {
		return nil, seq == s.seq.Load()
	}
	if seq+1 < s.firstSeq {
		return nil, false
	}

	out := make([][]byte, 0, len(s.buffer))
	for i, payload := range s.buffer {
		if s.firstSeq+int64(i) > seq {
			out = append(out, payload)
		}
	}
	return out, true
}

type SessionStore struct {
	mu       sync.Mutex
	sessions map[string]*Session
	now      func() time.Time
}

func NewSessionStore() *SessionStore {
	return &SessionStore{
		sessions: make(map[string]*Session),
		now:      time.Now,
	}
}

func (st *SessionStore) Create(userID, authSessionID string, guilds []string) *Session {
	session := &Session{
		ID:            newSessionID(),
		AuthSessionID: authSessionID,
		UserID:        userID,
		Guilds:        guilds,
		ExpiresAt:     st.now().Add(sessionTTL),
	}

	st.mu.Lock()
	st.sessions[session.ID] = session
	st.mu.Unlock()

	return session
}

func (st *SessionStore) Get(id string) (*Session, bool) {
	st.mu.Lock()
	defer st.mu.Unlock()

	session, ok := st.sessions[id]
	if !ok || session.revoked.Load() {
		return nil, false
	}
	if st.now().After(session.ExpiresAt) {
		// Не удаляем здесь: подписки в Hub снимает janitor через Sweep.
		return nil, false
	}
	return session, true
}

// Sweep возвращает истёкшие сессии, не удаляя их: Handler решает, есть ли
// у сессии активное соединение, и только потом удаляет.
func (st *SessionStore) Sweep(now time.Time) []*Session {
	st.mu.Lock()
	defer st.mu.Unlock()

	var expired []*Session
	for _, session := range st.sessions {
		if !session.revoked.Load() && now.After(session.ExpiresAt) {
			expired = append(expired, session)
		}
	}
	return expired
}

// Touch продлевает жизнь сессии после переподключения.
func (st *SessionStore) Touch(session *Session) {
	if session.revoked.Load() {
		return
	}
	st.mu.Lock()
	defer st.mu.Unlock()
	session.ExpiresAt = st.now().Add(sessionTTL)
	st.sessions[session.ID] = session
}

func (st *SessionStore) Delete(id string) {
	st.mu.Lock()
	defer st.mu.Unlock()
	if session, ok := st.sessions[id]; ok {
		session.revoked.Store(true)
	}
	delete(st.sessions, id)
}

// DeleteForUser удаляет сессии пользователя; sessionID == "" — все.
// Нужен при logout/смене пароля, чтобы старый сокет нельзя было возобновить.
func (st *SessionStore) DeleteForUser(userID, sessionID string) {
	st.mu.Lock()
	defer st.mu.Unlock()

	for id, session := range st.sessions {
		if session.UserID != userID {
			continue
		}
		if sessionID == "" || session.ID == sessionID {
			session.revoked.Store(true)
			delete(st.sessions, id)
		}
	}
}

// Len — для тестов и метрик.
func (st *SessionStore) Len() int {
	st.mu.Lock()
	defer st.mu.Unlock()
	return len(st.sessions)
}
