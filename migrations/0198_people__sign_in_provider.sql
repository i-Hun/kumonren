-- Owner: packages/people. The providers where people sign in beside the one of
-- the environment, kept by an administrator in the web UI. The client secret is
-- sealed with the vault of the hub, bound to the name here.
create sequence people.provider_revision;

create table people.sign_in_provider (
  name text primary key check (name ~ '^[a-z0-9][a-z0-9-]{0,39}$'),
  -- What the button of the sign-in page says.
  label text not null check (label <> ''),
  -- Who a person is depends on it, so it never changes.
  issuer text not null unique check (issuer like 'https://_%'),
  client_id text not null check (client_id <> ''),
  sealed_secret bytea not null check (sealed_secret <> ''),
  -- As KUMONREN_OIDC_SCOPES, _PARAMS and _REQUIRED_CLAIM write them.
  scopes text not null,
  params text not null,
  required_claim text not null,
  -- Otherwise a new person waits for an administrator.
  admits_everybody boolean not null,
  enabled boolean not null,
  -- New with every change, so that two people do not overwrite each other. Never
  -- the same twice, also not after a provider was removed and added again.
  revision integer not null default nextval('people.provider_revision'),
  changed_at timestamptz not null default clock_timestamp()
);
