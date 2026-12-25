-- A turn that ended so many minutes ago. The journal itself stamps only now.
with counter as (
  insert into audit.turn_counter (turn_id, last_sequence, final_sequence)
  values ($1, 1, 1)
)
insert into audit.event (turn_id, sequence, kind, facts, created_at)
values ($1, 1, 'turn.done', '{}', now() - make_interval(mins => $2));
