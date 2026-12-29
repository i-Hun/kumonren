-- Owner: packages/people. Applied migrations are never edited; add a new file.
-- Null until the person explicitly chooses an interface language.
alter table people.person
  add column language text check (language in ('en', 'ru'));
