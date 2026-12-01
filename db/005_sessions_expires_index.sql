-- 005. Индекс для очистки истёкших refresh-сессий.
-- Без него DELETE FROM user_sessions WHERE expires_at < ... сканирует
-- таблицу целиком; при ежедневной ротации токенов она растёт быстро.
-- Идемпотентно: на свежих базах индекс уже создан в 001_init.sql.

CREATE INDEX IF NOT EXISTS user_sessions_expires_idx ON user_sessions (expires_at);
