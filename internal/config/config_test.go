package config

import (
	"strings"
	"testing"
)

func strongConfig(env string) Config {
	return Config{
		AppEnv:           env,
		DatabaseURL:      "postgres://dc:strong-password@postgres:5432/voxnica?sslmode=disable",
		JWTSecret:        strings.Repeat("j", 32),
		LiveKitURL:       "wss://rtc.example.test",
		LiveKitAPIKey:    "prodkey",
		LiveKitAPISecret: strings.Repeat("l", 32),
		StorageEndpoint:  "s3.example.test",
		StorageAccessKey: "prodstorage",
		StorageSecretKey: strings.Repeat("s", 32),
	}
}

func TestValidateAllowsDevDefaults(t *testing.T) {
	if err := (Config{AppEnv: "dev"}).Validate(); err != nil {
		t.Fatalf("dev defaults должны проходить: %v", err)
	}
}

func TestValidateRejectsProdDefaults(t *testing.T) {
	cfg := Config{
		AppEnv:           "prod",
		DatabaseURL:      "postgres://dc:devpass@localhost:5432/voxnica?sslmode=disable",
		JWTSecret:        "dev-secret-change-me",
		LiveKitURL:       "ws://localhost:7880",
		LiveKitAPIKey:    "devkey",
		LiveKitAPISecret: "secret",
		StorageEndpoint:  "localhost:8333",
		StorageAccessKey: "dcstorage",
		StorageSecretKey: "devstorage123",
	}

	err := cfg.Validate()
	if err == nil {
		t.Fatal("production с dev-секретами должен падать")
	}
	for _, part := range []string{"JWT_SECRET", "LIVEKIT_API_KEY", "LIVEKIT_API_SECRET", "STORAGE_SECRET_KEY", "DATABASE_URL", "wss://", "STORAGE_ENDPOINT"} {
		if !strings.Contains(err.Error(), part) {
			t.Fatalf("в ошибке нет %q: %v", part, err)
		}
	}
}

func TestValidateAcceptsStrongConfig(t *testing.T) {
	for _, env := range []string{"prod", "stage"} {
		if err := strongConfig(env).Validate(); err != nil {
			t.Fatalf("%s: сильный конфиг отклонён: %v", env, err)
		}
	}
}

func TestValidateRejectsShortSecrets(t *testing.T) {
	cfg := strongConfig("prod")
	cfg.JWTSecret = "short"
	cfg.LiveKitAPISecret = "short"
	cfg.StorageSecretKey = "short"

	err := cfg.Validate()
	if err == nil {
		t.Fatal("короткие секреты должны отклоняться")
	}
}

func TestValidateDoesNotTreatUnknownEnvAsDev(t *testing.T) {
	cfg := Config{AppEnv: "production"}
	if err := cfg.Validate(); err == nil {
		t.Fatal("неизвестный env не должен считаться dev")
	}
}
