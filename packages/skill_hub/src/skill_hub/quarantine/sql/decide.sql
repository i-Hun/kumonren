insert into skill_hub.agent_quarantine
  (scope, name, revision, quarantined, actor, reason, turns, cancelled)
values ($1, $2, $3, $4, $5, $6, $7, $8);
