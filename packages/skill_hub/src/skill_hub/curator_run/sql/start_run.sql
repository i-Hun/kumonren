-- Writes nothing for an id that is taken, or while another rebuild of the skill
-- runs or waits for review.
insert into skill_hub.curator_run (
  id, scope, kind, skills, state, report, changes, model
)
values ($1, $2, $3, $4, 'running', $5::text::jsonb, $6::text::jsonb, $7)
on conflict do nothing;
