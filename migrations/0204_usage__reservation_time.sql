-- Owner: packages/usage. Applied migrations are never edited; add a new file.
-- A report of the company since a day reads only the requests since then. New
-- requests wait while it is built: 0.1 seconds for 400,000 of them.
create index reservation_created on usage.reservation (created_at);
