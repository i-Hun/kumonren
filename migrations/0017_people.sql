-- Owner: packages/people. Applied migrations are never edited; add a new file.
create schema people;

-- Everyone who has signed in. Other modules keep `id`: the hub made it, and it
-- never changes or goes to someone else. The provider knows the person by issuer
-- and subject. `confirmed_at` is when it last vouched for them, null after it
-- refused.
create table people.person (
  id text primary key check (id = 'local' or id ~ '^[0-9a-f]{32}$'),
  issuer text not null,
  subject text not null,
  name text not null,
  created_at timestamptz not null default clock_timestamp(),
  confirmed_at timestamptz,
  disabled_at timestamptz,
  unique (issuer, subject),
  constraint local_user_is_never_disabled check (id <> 'local' or disabled_at is null)
);

-- The one user of an installation without a provider.
insert into people.person (id, issuer, subject, name)
values ('local', 'local', 'local', 'Local user');

-- A signed-in browser. `id` is the digest of its cookie, and the refresh token is
-- encrypted with a key that only the cookie gives: a copy of this table opens
-- nothing.
create table people.browser_session (
  id text primary key check (id ~ '^[0-9a-f]{64}$'),
  person_id text not null references people.person (id),
  refresh_token bytea,
  started_at timestamptz not null default clock_timestamp(),
  seen_at timestamptz not null default clock_timestamp(),
  confirmed_at timestamptz not null default clock_timestamp(),
  -- One request asks the provider, the others wait for it.
  asking_since timestamptz
);

create index browser_session_of_person on people.browser_session (person_id);

-- Sign-ins that came back from the provider. Each may come back once.
create table people.used_attempt (
  id text primary key check (id ~ '^[0-9a-f]{64}$'),
  used_at timestamptz not null default clock_timestamp()
);
