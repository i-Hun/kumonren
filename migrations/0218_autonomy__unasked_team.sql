-- Owner: packages/autonomy. Applied migrations are never edited; add a new file.
-- The teams whose lead lets their agent run critical actions without a question.
-- Without a row the agent of a team asks, as an agent of a person does.
create table autonomy.unasked_team (
  team text primary key check (team ~ '^team/.{1,200}$')
);
