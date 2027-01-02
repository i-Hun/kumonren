insert into models.park (turn_id, until_at, resumes)
values ($1, clock_timestamp() + $2::int * interval '1 millisecond', 1)
on conflict (turn_id) do update
set until_at = excluded.until_at,
  -- A repeat of the same request before the reset is no further resume, and a
  -- sleep without money was none.
  resumes = case when models.park.for_money then 1 else models.park.resumes
    + case when models.park.until_at <= clock_timestamp() then 1 else 0 end end,
  for_money = false
returning resumes;
