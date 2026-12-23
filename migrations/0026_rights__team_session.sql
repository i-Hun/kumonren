-- Owner: packages/rights. Applied migrations are never edited; add a new file.

-- A conversation with a team agent belongs to the person who asked, and is
-- named once per person and team. No team means a personal conversation.
alter table rights.session
  add column team text references rights.scope (scope),
  drop constraint session_name_once_per_person,
  add constraint session_name_once_per_person_and_team
    unique nulls not distinct (person, name, team);
