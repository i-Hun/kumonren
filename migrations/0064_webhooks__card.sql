-- Owner: packages/webhooks. Applied migrations are never edited; add a new file.

-- A program of a team also hears how a card of the board of its team went. Such
-- a notice names the card and its attempt instead of a turn and a conversation.
alter table webhooks.notice
  alter column turn_id drop not null,
  alter column conversation drop not null,
  add column team text,
  add column task_id text,
  add column revision int,
  drop constraint notice_state_check,
  add constraint notice_state_check check (state in (
    'done', 'failed', 'stopped', 'waiting',
    'task_done', 'task_review', 'task_blocked'
  )),
  add constraint notice_names_its_subject check (
    case when state in ('task_done', 'task_review', 'task_blocked')
      then num_nonnulls(team, task_id, revision) = 3
        and num_nonnulls(turn_id, conversation) = 0
      else num_nonnulls(turn_id, conversation) = 2
        and num_nonnulls(team, task_id, revision) = 0
    end
  );
