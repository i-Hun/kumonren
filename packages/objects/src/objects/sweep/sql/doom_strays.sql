-- Ends the time of the strays that are older than `$1` seconds, and names the
-- ones of an earlier pass that did not come to its end. The oldest first; one
-- step takes at most a thousand.
update objects.stray
set state = 'doomed'
where name in (
  select name
  from objects.stray
  where state = 'doomed' or since < clock_timestamp() - make_interval(secs => $1)
  order by since
  limit 1000
)
returning name;
