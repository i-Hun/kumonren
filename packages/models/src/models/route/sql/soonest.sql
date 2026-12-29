-- The keys that were refused since they last answered, the earliest reset first.
select quota from models.cooldown
where quota = any($1)
order by until_at, quota;
