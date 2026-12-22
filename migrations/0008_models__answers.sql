-- Owner: packages/models. Applied migrations are never edited; add a new file.
create schema models;

-- The answer of one provider call. It is saved before the settlement, so a
-- replay after a crash repeats the answer and the charge, never the call.
create table models.answer (
  request_id text primary key,
  input_digest text not null,
  model text not null,
  output text not null,
  input_tokens bigint not null,
  output_tokens bigint not null,
  created_at timestamptz not null default clock_timestamp()
);

create function models.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'models.answer is append-only';
end
$$;

create trigger answer_is_append_only
before update or delete or truncate on models.answer
for each statement execute function models.refuse_change();
