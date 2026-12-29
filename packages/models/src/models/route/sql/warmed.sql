-- A route answered. A reset still ahead belongs to a newer refusal.
delete from models.cooldown
where quota = any($1) and until_at <= clock_timestamp();
