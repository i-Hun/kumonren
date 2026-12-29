-- Owner: packages/tasks. A setting belongs to one personal or team board;
-- it can be made before the first card exists.
create table tasks.board_model (
  board_id text primary key,
  model text check (model <> '')
);

-- An idempotent plan includes the entire ordered set of cards. As for model
-- changes, keep a digest, not a second copy of the request.
create table tasks.board_request (
  board_id text not null,
  operation text not null,
  request_key text not null,
  digest text not null,
  primary key (board_id, operation, request_key)
);

-- The original choice and originating chat are part of the create request.
-- Only card_model can subsequently change, including between attempts.
alter table tasks.task
  add column card_model text check (card_model <> ''),
  add column created_model text check (created_model <> ''),
  add column chat_model text check (chat_model <> '');

-- A running or past attempt never consults today's board setting. Attempts
-- by people and those made before this migration have no recorded model.
alter table tasks.claim
  add column model text check (model <> ''),
  add column model_source text check (model_source in ('card', 'setting', 'chat')),
  add constraint claim_model_with_source
    check ((model is null) = (model_source is null));
