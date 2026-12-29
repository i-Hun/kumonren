-- Owner: packages/tasks. A person chooses the model that reads facts for their
-- wiki, like the model of any other purpose.
alter table tasks.purpose_model
  drop constraint purpose_model_purpose_check,
  add constraint purpose_model_purpose_check check (purpose in
    ('chat', 'subagent', 'specialist', 'review', 'judge', 'scheduled',
     'compaction', 'extraction'));
