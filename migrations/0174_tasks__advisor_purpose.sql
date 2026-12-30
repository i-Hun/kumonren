-- Owner: packages/tasks. Only a personal board can choose an advisor model.
alter table tasks.purpose_model
  drop constraint purpose_model_purpose_check,
  add constraint purpose_model_purpose_check check (purpose in
    ('chat', 'subagent', 'specialist', 'review', 'judge', 'scheduled',
     'compaction', 'extraction', 'advisor')),
  add constraint purpose_model_advisor_personal_check
    check (purpose <> 'advisor' or starts_with(board_id, 'person/'));
