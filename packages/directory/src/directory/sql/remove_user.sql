update directory.entry
set removed = true, active = false
where id = $1 and not removed;
