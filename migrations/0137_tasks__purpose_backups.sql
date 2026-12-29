-- Owner: packages/tasks. Ordered backup models of a purpose, same scopes as
-- purpose_model. The card purpose is stored here too.
create table tasks.purpose_backup (
  board_id text not null,
  purpose text not null check (purpose in
    ('chat', 'card', 'subagent', 'specialist', 'review', 'scheduled', 'judge',
      'compaction')),
  position integer not null check (position > 0),
  model text not null check (model <> ''),
  primary key (board_id, purpose, position),
  unique (board_id, purpose, model)
);
