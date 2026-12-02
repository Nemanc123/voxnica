-- 006. Журнал применённых миграций.
--
-- Зачем: readyz должен отличать «схема свежая» от «файл миграции забыли».
-- До этого проверка был фиксированный список объектов, и отсутствие индекса
-- 005 или бэкфилла 004 не было видно.
--
-- Версии — имена файлов без .sql. 002_seed.sql сюда не входит: это демо-данные
-- для чистой базы, а не миграция production.
--
-- Миграции 001–005 уже применены на существующих базах. Этот файл создаёт
-- журнал и фиксирует baseline. Проверяем ключевые объекты, чтобы не отметить
-- неприменённую миграцию: индекс 005 и колонка 003.

BEGIN;

CREATE TABLE IF NOT EXISTS schema_migrations (
    version     text PRIMARY KEY,
    applied_at  timestamptz NOT NULL DEFAULT now()
);

DO $$
BEGIN
    IF to_regclass('public.user_sessions_expires_idx') IS NULL THEN
        RAISE EXCEPTION '005_sessions_expires_index is not applied';
    END IF;
    IF NOT EXISTS (
        SELECT 1
          FROM information_schema.columns
         WHERE table_schema = 'public'
           AND table_name = 'relationships'
           AND column_name = 'blocked_prev'
    ) THEN
        RAISE EXCEPTION '003_block_prev is not applied';
    END IF;
END $$;

INSERT INTO schema_migrations (version) VALUES
    ('001_init'),
    ('002_username_hyphen'),
    ('003_block_prev'),
    ('004_read_states_backfill'),
    ('005_sessions_expires_index'),
    ('006_schema_migrations')
ON CONFLICT (version) DO NOTHING;

COMMIT;
