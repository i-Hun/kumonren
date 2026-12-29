-- Owner: packages/tasks. An erased person or board kept its backup models until
-- now. Every choice of backups leaves a request of its board, and only an erasure
-- removes requests: backups without one are what an erasure left behind.
delete from tasks.purpose_backup b
where not exists (
  select 1 from tasks.board_request r
  where r.board_id = b.board_id and r.operation = 'backups'
);
