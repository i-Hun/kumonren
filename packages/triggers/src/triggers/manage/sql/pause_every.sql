update triggers.trigger
set paused = true
where not paused and removed_at is null
  and (next_at is not null or check_kind is not null);
