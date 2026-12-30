-- Owner: packages/agent_distribution. Applied migrations are never edited; add a new file.
create schema agent_distribution;

-- One reviewed source per person. Entries record only digests and resource
-- identities; the owning modules keep their own texts and activation states.
create table agent_distribution.installation (
  owner text primary key,
  name text not null,
  source text not null,
  commit_id text not null check (commit_id ~ '^([0-9a-f]{40}|[0-9a-f]{64})$'),
  reviewed text not null check (reviewed ~ '^[0-9a-f]{64}$'),
  approval text not null check (approval ~ '^[0-9a-f]{64}$'),
  revision bigint not null check (revision > 0),
  entries text not null
);
