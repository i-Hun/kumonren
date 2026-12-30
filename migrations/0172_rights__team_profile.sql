-- Owner: packages/rights. Applied migrations are never edited; add a new file.
create table rights.team_profile (
  scope text primary key references rights.scope (scope) check (scope like 'team/%'),
  name text not null check (name <> ''),
  mark text not null check (mark in ('users', 'compass', 'flask-conical', 'layers', 'rocket', 'shield'))
);
