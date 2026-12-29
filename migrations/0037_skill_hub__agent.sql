-- Owner: packages/skill_hub. Applied migrations are never edited; add a new file.

-- An agent is kept like a skill, with `AGENT.md` in place of `SKILL.md`. The
-- digest names the text, so what it is never changes.
alter table skill_hub.card
  add column agent boolean not null default false;
