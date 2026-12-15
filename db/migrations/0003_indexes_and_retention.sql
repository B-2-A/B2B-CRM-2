-- 0003: missing indexes (audit D1) and data retention (audit D3, S6).
-- Runs inside one transaction (db/migrate.mjs), so no CREATE INDEX CONCURRENTLY here. On a large
-- production database create these concurrently by hand first, then record the migration.

-- Login and the "own_*" policies look memberships up by user; the only unique index leads with tenant_id.
CREATE INDEX memberships_user_idx ON memberships (user_id);
-- Disable/revoke queries select refresh tokens by membership.
CREATE INDEX refresh_tokens_membership_idx ON refresh_tokens (tenant_id, membership_id);
-- Child lookups by contact (customer deletion checks, contact timeline).
CREATE INDEX activities_contact_idx ON activities (tenant_id, contact_id) WHERE contact_id IS NOT NULL;
CREATE INDEX tasks_contact_idx ON tasks (tenant_id, contact_id) WHERE contact_id IS NOT NULL;
-- Retention sweeps filter on these.
CREATE INDEX refresh_tokens_expires_idx ON refresh_tokens (expires_at);
CREATE INDEX idempotency_keys_created_idx ON idempotency_keys (created_at);
CREATE INDEX import_jobs_expires_idx ON import_jobs (expires_at);

-- Retention sweep across ALL tenants. SECURITY DEFINER (owner bypasses RLS) because no tenant context
-- applies to a housekeeping job. It deletes only rows that are already useless:
--   * refresh tokens expired more than 7 days ago (reuse detection only needs live families),
--   * idempotency keys older than 30 days (a queued offline create older than that is no longer replayed),
--   * staged import rows of expired previews (personal data) are wiped, and import jobs older than 30 days deleted.
-- Returns the number of rows removed or wiped per category. EXECUTE is granted to the app role only.
CREATE FUNCTION purge_expired_data()
  RETURNS TABLE (refresh_tokens_deleted bigint, idempotency_keys_deleted bigint, import_staged_wiped bigint, import_jobs_deleted bigint)
  LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
  AS $$
DECLARE a bigint; b bigint; c bigint; d bigint;
BEGIN
  DELETE FROM refresh_tokens WHERE expires_at < now() - interval '7 days';
  GET DIAGNOSTICS a = ROW_COUNT;
  DELETE FROM idempotency_keys WHERE created_at < now() - interval '30 days';
  GET DIAGNOSTICS b = ROW_COUNT;
  UPDATE import_jobs SET staged_rows = NULL, status = 'expired'
   WHERE expires_at < now() AND staged_rows IS NOT NULL;
  GET DIAGNOSTICS c = ROW_COUNT;
  DELETE FROM import_jobs WHERE created_at < now() - interval '30 days';
  GET DIAGNOSTICS d = ROW_COUNT;
  RETURN QUERY SELECT a, b, c, d;
END $$;
REVOKE ALL ON FUNCTION purge_expired_data() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION purge_expired_data() TO crm_app;
