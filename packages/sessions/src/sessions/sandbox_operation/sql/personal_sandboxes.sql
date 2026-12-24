-- The sandboxes that keep a disk: every one that a session names. ':turn' says
-- that each turn gets a sandbox of its own, which is removed with its files.
select distinct sandbox_name
from sessions.session
where sandbox_name <> ':turn'
order by sandbox_name;
