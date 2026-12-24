insert into api_keys.request_window as w (owner, minute, used)
values ($1, floor(extract(epoch from clock_timestamp()) / 60)::bigint, 1)
on conflict (owner) do update
set
  used = case
    when w.minute >= excluded.minute then least(w.used, 1000000000) + 1
    else 1
  end,
  minute = greatest(w.minute, excluded.minute)
returning
  used,
  (60 - floor(extract(epoch from clock_timestamp()))::bigint % 60)::bigint
    as seconds_left;
