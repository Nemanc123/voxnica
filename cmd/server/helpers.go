package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"log/slog"
	"time"

	"github.com/redis/go-redis/v9"

	"github.com/Nemanc123/voxnica/internal/store"
)

// newNodeID даёт идентификатор процесса, чтобы узел не получал собственные
// события обратно через Redis.
func newNodeID() string {
	buf := make([]byte, 8)
	if _, err := rand.Read(buf); err != nil {
		return "node"
	}
	return hex.EncodeToString(buf)
}

// connectRedis возвращает nil, если Redis недоступен: сервер продолжает
// работать без межузловой рассылки, только с локальным хабом.
// purgeSessionsLoop удаляет истёкшие refresh-сессии раз в сутки. Таблица
// иначе растёт на строку за каждый refresh.
func purgeSessionsLoop(ctx context.Context, st *store.Store) {
	purge := func() {
		n, err := st.PurgeExpiredSessions(ctx, time.Now().Add(-30*24*time.Hour))
		if err != nil {
			slog.Warn("purge expired sessions", "err", err)
			return
		}
		if n > 0 {
			slog.Info("purged expired sessions", "deleted", n)
		}
	}

	purge()
	ticker := time.NewTicker(24 * time.Hour)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			purge()
		}
	}
}

func connectRedis(ctx context.Context, rawURL string) *redis.Client {
	opts, err := redis.ParseURL(rawURL)
	if err != nil {
		slog.Warn("redis: parse address", "err", err)
		return nil
	}

	client := redis.NewClient(opts)

	pingCtx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()

	if err := client.Ping(pingCtx).Err(); err != nil {
		slog.Warn("redis unavailable: events stay on this node", "err", err)
		_ = client.Close()
		return nil
	}

	slog.Info("redis connected")
	return client
}
