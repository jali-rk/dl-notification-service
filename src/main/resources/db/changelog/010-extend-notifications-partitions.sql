-- liquibase formatted sql

-- 002 only created monthly partitions up to 2026-11, so every insert from
-- 2026-12-01 failed with "no partition of relation notifications found for row".
-- This adds months 2026-12 through 2030-12, same shape as 002 (8 hash
-- subpartitions by user_id), plus a DEFAULT partition so a missing month can
-- never block sending again. Indexes on the parent table are inherited
-- automatically by new partitions.

-- changeset system:010-01-extend-monthly-partitions splitStatements:false endDelimiter:END_PARTITIONS
DO $BODY$
DECLARE
  part_start DATE := DATE '2026-12-01';
  end_date   DATE := DATE '2031-01-01';
  part_end   DATE;
  suffix     TEXT;
  i          INT;
BEGIN
  WHILE part_start < end_date LOOP
    part_end := (part_start + INTERVAL '1 month')::DATE;
    suffix := to_char(part_start, 'YYYY_MM');

    EXECUTE format(
      'CREATE TABLE IF NOT EXISTS notifications_%s PARTITION OF notifications FOR VALUES FROM (%L) TO (%L) PARTITION BY HASH (user_id)'
      , suffix, part_start, part_end
    );

    FOR i IN 0..7 LOOP
      EXECUTE format(
        'CREATE TABLE IF NOT EXISTS notifications_%s_h%s PARTITION OF notifications_%s FOR VALUES WITH (MODULUS 8, REMAINDER %s)'
        , suffix, i, suffix, i
      );
      EXECUTE format(
        'CREATE OR REPLACE TRIGGER trg_notifications_%s_h%s_updated_at BEFORE UPDATE ON notifications_%s_h%s FOR EACH ROW EXECUTE FUNCTION update_updated_at_column()'
        , suffix, i, suffix, i
      );
    END LOOP;

    part_start := part_end;
  END LOOP;
END $BODY$;
END_PARTITIONS

-- changeset system:010-02-default-partition splitStatements:false endDelimiter:END_DEFAULT
-- Safety net: rows outside every monthly range land here instead of failing.
-- If rows ever end up in it, move them out before adding a partition for
-- that month (Postgres refuses to attach a range the default already holds).
CREATE TABLE IF NOT EXISTS notifications_default PARTITION OF notifications DEFAULT;
CREATE OR REPLACE TRIGGER trg_notifications_default_updated_at BEFORE UPDATE ON notifications_default FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
END_DEFAULT
