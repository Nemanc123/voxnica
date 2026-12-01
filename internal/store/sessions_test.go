package store_test

// Интеграционный тест очистки сессий. Требует живой PostgreSQL:
// без DATABASE_URL тест пропускается.

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"os"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/Nemanc123/voxnica/internal/store"
)

func TestPurgeExpiredSessions(t *testing.T) {
	url := os.Getenv("DATABASE_URL")
	if url == "" {
		t.Skip("DATABASE_URL не задан — интеграционные тесты пропущены")
	}

	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatalf("подключение к базе: %v", err)
	}
	t.Cleanup(pool.Close)

	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatalf("транзакция: %v", err)
	}
	t.Cleanup(func() { _ = tx.Rollback(context.Background()) })

	st := store.New(tx)

	buf := make([]byte, 5)
	if _, err := rand.Read(buf); err != nil {
		t.Fatalf("случайное имя: %v", err)
	}
	user, err := st.CreateUser(ctx, store.CreateUserParams{
		Username:     "u" + hex.EncodeToString(buf),
		PasswordHash: "$argon2id$v=19$m=65536,t=3,p=4$c2FsdA$aGFzaA",
	})
	if err != nil {
		t.Fatalf("создание пользователя: %v", err)
	}

	hash := func() []byte {
		b := make([]byte, 32)
		if _, err := rand.Read(b); err != nil {
			t.Fatalf("случайный хеш: %v", err)
		}
		return b
	}

	now := time.Now()
	liveHash := hash()
	if _, err := st.CreateSession(ctx, store.CreateSessionParams{
		UserID:    user.ID,
		TokenHash: liveHash,
		ExpiresAt: now.Add(24 * time.Hour),
	}); err != nil {
		t.Fatalf("живая сессия: %v", err)
	}

	expiredHash := hash()
	if _, err := st.CreateSession(ctx, store.CreateSessionParams{
		UserID:    user.ID,
		TokenHash: expiredHash,
		ExpiresAt: now.Add(24 * time.Hour),
	}); err != nil {
		t.Fatalf("истёкшая сессия: %v", err)
	}

	// Сдвигаем в прошлое обе даты: CHECK требует expires_at > created_at.
	if _, err := tx.Exec(ctx, `
		UPDATE user_sessions
		   SET created_at = $1, expires_at = $2
		 WHERE token_hash = $3`,
		now.Add(-60*24*time.Hour), now.Add(-31*24*time.Hour), expiredHash); err != nil {
		t.Fatalf("старение сессии: %v", err)
	}

	deleted, err := st.PurgeExpiredSessions(ctx, now.Add(-30*24*time.Hour))
	if err != nil {
		t.Fatalf("очистка: %v", err)
	}
	if deleted != 1 {
		t.Fatalf("удалено %d сессий, ожидали 1", deleted)
	}

	if _, err := st.SessionByTokenHash(ctx, liveHash); err != nil {
		t.Fatalf("живая сессия удалена: %v", err)
	}
	if _, err := st.SessionByTokenHash(ctx, expiredHash); err != store.ErrNotFound {
		t.Fatalf("истёкшая сессия осталась: %v", err)
	}
}
