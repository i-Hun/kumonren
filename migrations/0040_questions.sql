-- Owner: packages/questions. Applied migrations are never edited; add a new file.
create schema questions;

-- One question of a turn to its person, with a choice of answers. It is not an
-- approval: no answer permits an action.
--
-- Without an answer before `expires_at` the turn goes on with `fallback`. The
-- clock of the database decides, so this needs no background job.
create table questions.question (
  question_id text primary key,
  turn_id text not null,
  text text not null,
  options text[] not null,
  fallback text not null,
  answer text,
  answered_at timestamptz,
  -- When the turn heard that nobody answered.
  lapsed_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null,
  constraint question_has_a_choice
    check (cardinality(options) between 2 and 5 and array_position(options, null) is null),
  constraint question_fallback_is_an_option check (fallback = any (options)),
  constraint question_answer_is_whole
    check ((answer is null) = (answered_at is null)),
  constraint question_lapses_without_an_answer
    check (lapsed_at is null or answer is null),
  constraint question_expires_after_creation check (expires_at > created_at)
);

create index question_by_turn on questions.question (turn_id);
