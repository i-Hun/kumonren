-- Whether one of these keys has cooled since it last answered.
select exists (
  select 1 from models.cooldown where quota = any($1)
) as cooled;
