-- Owner: packages/people. Applied migrations are never edited; add a new file.

-- What lets the hub ask the provider about a person whose browser is away: a
-- refresh token of its own, apart from the ones of browser sessions. It is
-- encrypted with a secret that is not in the database. No row: never given, or
-- lost at the provider.
create table people.background_grant (
  person_id text primary key references people.person (id),
  -- Null: the person withdrew it, and a sign-in must not bring it back.
  sealed bytea,
  -- One caller asks, and nobody asks again within a minute after silence.
  asking_since timestamptz,
  -- When the provider gave no answer to the last question.
  silent_at timestamptz,
  granted_at timestamptz not null default clock_timestamp()
);
