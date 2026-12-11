-- 0001_foundation.sql
-- Multi-tenant foundation: identity, tenancy, RBAC, audit log, customers (RLS canary).
-- Isolation model: every tenant-owned table has tenant_id + ENABLE/FORCE ROW LEVEL SECURITY.
-- The tenant is taken from the transaction-local setting app.tenant_id, which the API sets
-- from the AUTHENTICATED identity only (never from client input).

CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS citext;

-- Application role: cannot bypass RLS, owns nothing, cannot create objects.
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'crm_app') THEN
    CREATE ROLE crm_app LOGIN NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;
  END IF;
END $$;

-- ---------------------------------------------------------------- context helpers
CREATE FUNCTION app_tenant() RETURNS uuid
  LANGUAGE sql STABLE
  AS $$ SELECT nullif(current_setting('app.tenant_id', true), '')::uuid $$;

CREATE FUNCTION app_user() RETURNS uuid
  LANGUAGE sql STABLE
  AS $$ SELECT nullif(current_setting('app.user_id', true), '')::uuid $$;

-- ---------------------------------------------------------------- tenants
CREATE TABLE tenants (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name        text NOT NULL CHECK (length(name) BETWEEN 2 AND 200),
  slug        citext NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9][a-z0-9-]{1,62}$'),
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','closed')),
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------- users (global identity)
CREATE TABLE users (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email               citext NOT NULL UNIQUE,
  password_hash       text NOT NULL,
  status              text NOT NULL DEFAULT 'active' CHECK (status IN ('active','disabled')),
  failed_login_count  integer NOT NULL DEFAULT 0,
  locked_until        timestamptz,
  mfa_enabled         boolean NOT NULL DEFAULT false,
  totp_secret_enc     text,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------- RBAC
CREATE TABLE permissions (
  key          text PRIMARY KEY,
  description  text NOT NULL
);

CREATE TABLE roles (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id   uuid NOT NULL REFERENCES tenants(id),
  key         text NOT NULL CHECK (key ~ '^[a-z][a-z0-9_]{1,40}$'),
  name        text NOT NULL,
  is_system   boolean NOT NULL DEFAULT false,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, key)
);

CREATE TABLE role_permissions (
  tenant_id       uuid NOT NULL,
  role_id         uuid NOT NULL,
  permission_key  text NOT NULL REFERENCES permissions(key),
  PRIMARY KEY (role_id, permission_key),
  FOREIGN KEY (tenant_id, role_id) REFERENCES roles(tenant_id, id)
);

CREATE TABLE memberships (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id   uuid NOT NULL REFERENCES tenants(id),
  user_id     uuid NOT NULL REFERENCES users(id),
  role_id     uuid NOT NULL,
  status      text NOT NULL DEFAULT 'active' CHECK (status IN ('active','disabled')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, user_id),
  -- Composite FK: a membership can only point at a role of the SAME tenant.
  FOREIGN KEY (tenant_id, role_id) REFERENCES roles(tenant_id, id)
);

-- ---------------------------------------------------------------- sessions
CREATE TABLE refresh_tokens (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id      uuid NOT NULL REFERENCES tenants(id),
  user_id        uuid NOT NULL REFERENCES users(id),
  membership_id  uuid NOT NULL,
  family_id      uuid NOT NULL,
  token_hash     text NOT NULL,
  expires_at     timestamptz NOT NULL,
  used_at        timestamptz,
  revoked_at     timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, membership_id) REFERENCES memberships(tenant_id, id)
);
CREATE INDEX refresh_tokens_family_idx ON refresh_tokens (tenant_id, family_id);

-- ---------------------------------------------------------------- customers (RLS canary for Phase 2)
CREATE TABLE customers (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id             uuid NOT NULL REFERENCES tenants(id),
  name                  text NOT NULL CHECK (length(name) BETWEEN 1 AND 300),
  owner_membership_id   uuid NOT NULL,
  created_by            uuid NOT NULL REFERENCES users(id),
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  version               integer NOT NULL DEFAULT 1,
  archived_at           timestamptz,
  FOREIGN KEY (tenant_id, owner_membership_id) REFERENCES memberships(tenant_id, id)
);
CREATE INDEX customers_tenant_idx ON customers (tenant_id, created_at DESC);

-- ---------------------------------------------------------------- audit log (append-only, hash-chained per tenant)
CREATE TABLE audit_log (
  id             bigserial PRIMARY KEY,
  tenant_id      uuid NOT NULL REFERENCES tenants(id),
  seq            bigint NOT NULL,
  actor_user_id  uuid,
  action         text NOT NULL,
  entity_type    text,
  entity_id      text,
  metadata       jsonb NOT NULL DEFAULT '{}'::jsonb,
  ip             text,
  prev_hash      text NOT NULL,
  hash           text NOT NULL,
  created_at     timestamptz NOT NULL,
  UNIQUE (tenant_id, seq)
);

CREATE FUNCTION audit_log_chain() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  prev_seq  bigint;
  prev_hash text;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.tenant_id::text, 42));
  SELECT a.seq, a.hash INTO prev_seq, prev_hash
    FROM audit_log a WHERE a.tenant_id = NEW.tenant_id ORDER BY a.seq DESC LIMIT 1;
  NEW.seq        := coalesce(prev_seq, 0) + 1;
  NEW.prev_hash  := coalesce(prev_hash, 'GENESIS');
  NEW.created_at := clock_timestamp();
  NEW.hash := encode(digest(
      NEW.prev_hash || '|' || NEW.tenant_id::text || '|' || NEW.seq::text || '|' ||
      coalesce(NEW.actor_user_id::text, '') || '|' || NEW.action || '|' ||
      coalesce(NEW.entity_type, '') || '|' || coalesce(NEW.entity_id, '') || '|' ||
      NEW.metadata::text || '|' || NEW.created_at::text, 'sha256'), 'hex');
  RETURN NEW;
END $$;

CREATE TRIGGER audit_log_chain_trg BEFORE INSERT ON audit_log
  FOR EACH ROW EXECUTE FUNCTION audit_log_chain();

CREATE FUNCTION audit_log_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'audit_log is append-only' USING ERRCODE = 'insufficient_privilege';
END $$;

CREATE TRIGGER audit_log_no_update BEFORE UPDATE OR DELETE ON audit_log
  FOR EACH ROW EXECUTE FUNCTION audit_log_immutable();
CREATE TRIGGER audit_log_no_truncate BEFORE TRUNCATE ON audit_log
  FOR EACH STATEMENT EXECUTE FUNCTION audit_log_immutable();

-- Recomputes the chain for the CURRENT tenant (RLS-limited). Returns false on any break.
CREATE FUNCTION audit_verify_chain() RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE
  r record;
  expected_prev text := 'GENESIS';
  expected_seq  bigint := 1;
  calc text;
BEGIN
  FOR r IN SELECT * FROM audit_log ORDER BY seq LOOP
    calc := encode(digest(
        r.prev_hash || '|' || r.tenant_id::text || '|' || r.seq::text || '|' ||
        coalesce(r.actor_user_id::text, '') || '|' || r.action || '|' ||
        coalesce(r.entity_type, '') || '|' || coalesce(r.entity_id, '') || '|' ||
        r.metadata::text || '|' || r.created_at::text, 'sha256'), 'hex');
    IF r.seq <> expected_seq OR r.prev_hash <> expected_prev OR r.hash <> calc THEN
      RETURN false;
    END IF;
    expected_prev := r.hash;
    expected_seq := expected_seq + 1;
  END LOOP;
  RETURN true;
END $$;

-- ---------------------------------------------------------------- login lookup (pre-tenant)
-- Email -> user row, before any tenant/user context exists. SECURITY DEFINER so the app role
-- needs no blanket SELECT on users. Returns at most one row; no listing possible.
CREATE FUNCTION auth_find_user(p_email citext)
  RETURNS SETOF users
  LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
  AS $$ SELECT * FROM users WHERE email = p_email LIMIT 1 $$;
REVOKE ALL ON FUNCTION auth_find_user(citext) FROM PUBLIC;

-- ---------------------------------------------------------------- Row-Level Security
ALTER TABLE tenants        ENABLE ROW LEVEL SECURITY; ALTER TABLE tenants        FORCE ROW LEVEL SECURITY;
ALTER TABLE roles          ENABLE ROW LEVEL SECURITY; ALTER TABLE roles          FORCE ROW LEVEL SECURITY;
ALTER TABLE role_permissions ENABLE ROW LEVEL SECURITY; ALTER TABLE role_permissions FORCE ROW LEVEL SECURITY;
ALTER TABLE memberships    ENABLE ROW LEVEL SECURITY; ALTER TABLE memberships    FORCE ROW LEVEL SECURITY;
ALTER TABLE refresh_tokens ENABLE ROW LEVEL SECURITY; ALTER TABLE refresh_tokens FORCE ROW LEVEL SECURITY;
ALTER TABLE customers      ENABLE ROW LEVEL SECURITY; ALTER TABLE customers      FORCE ROW LEVEL SECURITY;
ALTER TABLE audit_log      ENABLE ROW LEVEL SECURITY; ALTER TABLE audit_log      FORCE ROW LEVEL SECURITY;
-- users is global identity: RLS on, but NOT forced so SECURITY DEFINER lookup (owner) can read.
ALTER TABLE users          ENABLE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON roles
  USING (tenant_id = app_tenant()) WITH CHECK (tenant_id = app_tenant());
CREATE POLICY tenant_isolation ON role_permissions
  USING (tenant_id = app_tenant()) WITH CHECK (tenant_id = app_tenant());
CREATE POLICY tenant_isolation ON refresh_tokens
  USING (tenant_id = app_tenant()) WITH CHECK (tenant_id = app_tenant());
CREATE POLICY tenant_isolation ON customers
  USING (tenant_id = app_tenant()) WITH CHECK (tenant_id = app_tenant());
CREATE POLICY tenant_isolation ON audit_log
  USING (tenant_id = app_tenant()) WITH CHECK (tenant_id = app_tenant());

CREATE POLICY tenant_isolation ON memberships
  USING (tenant_id = app_tenant()) WITH CHECK (tenant_id = app_tenant());
-- A user may list THEIR OWN memberships across tenants (login tenant selection).
CREATE POLICY own_memberships ON memberships FOR SELECT USING (user_id = app_user());

CREATE POLICY tenant_isolation ON tenants
  USING (id = app_tenant()) WITH CHECK (id = app_tenant());
CREATE POLICY own_tenants ON tenants FOR SELECT
  USING (id IN (SELECT tenant_id FROM memberships WHERE user_id = app_user()));

CREATE POLICY self_or_same_tenant ON users FOR SELECT
  USING (id = app_user()
         OR id IN (SELECT user_id FROM memberships WHERE tenant_id = app_tenant()));
CREATE POLICY self_insert ON users FOR INSERT WITH CHECK (id = app_user());
CREATE POLICY self_update ON users FOR UPDATE USING (id = app_user()) WITH CHECK (id = app_user());

-- ---------------------------------------------------------------- Privileges for the app role
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO crm_app;
GRANT SELECT, INSERT, UPDATE         ON tenants, users, roles, memberships, customers TO crm_app;
GRANT SELECT, INSERT                 ON role_permissions, audit_log TO crm_app;
GRANT DELETE                         ON role_permissions TO crm_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON refresh_tokens TO crm_app;
GRANT SELECT                         ON permissions TO crm_app;
GRANT USAGE ON SEQUENCE audit_log_id_seq TO crm_app;
GRANT EXECUTE ON FUNCTION app_tenant(), app_user(), audit_verify_chain() TO crm_app;
GRANT EXECUTE ON FUNCTION auth_find_user(citext) TO crm_app;

-- ---------------------------------------------------------------- Seed: global permission catalogue
INSERT INTO permissions (key, description) VALUES
  ('customers.read',     'Read own customers'),
  ('customers.read_all', 'Read all customers in the company'),
  ('customers.write',    'Create and edit customers'),
  ('customers.archive',  'Archive and restore customers'),
  ('members.read',       'List employees'),
  ('members.manage',     'Create and disable employees'),
  ('roles.manage',       'Edit roles and permissions'),
  ('audit.read',         'Read the audit log'),
  ('company.manage',     'Edit company profile and settings');
