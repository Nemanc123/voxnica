// Package config собирает настройки из переменных окружения.
//
// Значения по умолчанию рассчитаны на локальную разработку:
// база живёт в Docker на localhost:5432 с паролем devpass.
// На сервере всё задаётся через переменные окружения, умолчания не используются.
package config

import (
	"fmt"
	"log/slog"
	"os"
	"strings"
	"time"
)

type Config struct {
	AppEnv      string
	HTTPAddr    string
	DatabaseURL string
	LogLevel    slog.Level

	JWTSecret  string
	AccessTTL  time.Duration
	RefreshTTL time.Duration

	RedisURL string

	// TrustedProxies — CIDR/IP прокси, которым доверяем X-Real-IP и
	// X-Forwarded-For. Пусто — заголовки игнорируются (запрос идёт напрямую).
	TrustedProxies []string

	StorageEndpoint  string
	StorageAccessKey string
	StorageSecretKey string
	StorageBucket    string
	StorageUseSSL    bool

	LiveKitURL       string
	LiveKitAPIKey    string
	LiveKitAPISecret string
	LiveKitTokenTTL  time.Duration
}

func Load() Config {
	return Config{
		AppEnv:      strings.ToLower(env("APP_ENV", "dev")),
		HTTPAddr:    env("HTTP_ADDR", ":8080"),
		DatabaseURL: env("DATABASE_URL", "postgres://dc:devpass@localhost:5432/voxnica?sslmode=disable"),
		LogLevel:    parseLevel(env("LOG_LEVEL", "info")),
		JWTSecret:   env("JWT_SECRET", "dev-secret-change-me"),
		AccessTTL:   parseDuration("ACCESS_TTL", 15*time.Minute),
		RefreshTTL:  parseDuration("REFRESH_TTL", 720*time.Hour), // 30 дней
		RedisURL:    env("REDIS_URL", "redis://localhost:6379/0"),

		TrustedProxies: envList("TRUSTED_PROXY_CIDRS"),

		StorageEndpoint:  env("STORAGE_ENDPOINT", "localhost:8333"),
		StorageAccessKey: env("STORAGE_ACCESS_KEY", "dcstorage"),
		StorageSecretKey: env("STORAGE_SECRET_KEY", "devstorage123"),
		StorageBucket:    env("STORAGE_BUCKET", "voxnica"),
		StorageUseSSL:    envBool("STORAGE_USE_SSL", false),

		// --dev у LiveKit использует ровно эти ключи. На сервере — свои.
		LiveKitURL:       env("LIVEKIT_URL", "ws://localhost:7880"),
		LiveKitAPIKey:    env("LIVEKIT_API_KEY", "devkey"),
		LiveKitAPISecret: env("LIVEKIT_API_SECRET", "secret"),
		LiveKitTokenTTL:  parseDuration("LIVEKIT_TOKEN_TTL", 10*time.Minute),
	}
}

// Validate не даёт production/stage стартовать с dev-секретами и
// локальными адресами. В dev-режиме проверки отключены.
func (c Config) Validate() error {
	if c.AppEnv == "dev" {
		return nil
	}

	const minSecretLen = 32
	var problems []string
	check := func(ok bool, message string) {
		if !ok {
			problems = append(problems, message)
		}
	}

	check(len(c.JWTSecret) >= minSecretLen && c.JWTSecret != "dev-secret-change-me",
		"JWT_SECRET must be a random value of at least 32 characters")
	check(c.LiveKitAPIKey != "" && c.LiveKitAPIKey != "devkey",
		"LIVEKIT_API_KEY must not be the development key")
	check(len(c.LiveKitAPISecret) >= minSecretLen && c.LiveKitAPISecret != "secret",
		"LIVEKIT_API_SECRET must be a random value of at least 32 characters")
	check(len(c.StorageSecretKey) >= minSecretLen && c.StorageSecretKey != "devstorage123",
		"STORAGE_SECRET_KEY must be a random value of at least 32 characters")
	check(c.StorageAccessKey != "" && c.StorageAccessKey != "dcstorage",
		"STORAGE_ACCESS_KEY must not be the development key")
	check(!strings.Contains(c.DatabaseURL, "devpass"),
		"DATABASE_URL must not use the development password")
	check(strings.HasPrefix(c.LiveKitURL, "wss://"),
		"LIVEKIT_URL must use wss:// outside dev")
	check(!strings.HasPrefix(c.StorageEndpoint, "localhost") &&
		!strings.HasPrefix(c.StorageEndpoint, "127.0.0.1"),
		"STORAGE_ENDPOINT must not point to localhost outside dev")

	if len(problems) > 0 {
		return fmt.Errorf("unsafe %s configuration: %s", c.AppEnv, strings.Join(problems, "; "))
	}
	return nil
}

func parseDuration(key string, fallback time.Duration) time.Duration {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return fallback
	}
	d, err := time.ParseDuration(raw)
	if err != nil {
		slog.Warn("failed to parse duration, using default", "key", key, "value", raw)
		return fallback
	}
	return d
}

func env(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

// envList читает список через запятую; пустые элементы отбрасываются.
func envList(key string) []string {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return nil
	}

	out := make([]string, 0, 4)
	for _, item := range strings.Split(raw, ",") {
		if value := strings.TrimSpace(item); value != "" {
			out = append(out, value)
		}
	}
	return out
}

func envBool(key string, fallback bool) bool {
	raw := strings.ToLower(strings.TrimSpace(os.Getenv(key)))
	if raw == "" {
		return fallback
	}
	switch raw {
	case "1", "true", "yes", "on":
		return true
	case "0", "false", "no", "off":
		return false
	default:
		slog.Warn("failed to parse bool, using default",
			"key", key, "value", raw, "fallback", fallback)
		return fallback
	}
}

func parseLevel(s string) slog.Level {
	switch strings.ToLower(s) {
	case "debug":
		return slog.LevelDebug
	case "warn":
		return slog.LevelWarn
	case "error":
		return slog.LevelError
	default:
		return slog.LevelInfo
	}
}
