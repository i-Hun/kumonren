create schema browser;
create table browser.login (
  person_id text not null,
  origin text not null,
  username text not null,
  sealed bytea not null,          -- sealed by the hub; never clear text
  created_at timestamptz not null default clock_timestamp(),
  primary key (person_id, origin)
);
