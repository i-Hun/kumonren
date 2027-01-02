-- Owner: packages/installation. Applied migrations are never edited; add a new file.

-- The oldest hub that may work on this schema, by the number of the newest
-- migration that it knows. Older ones stop. A migration that takes away what a
-- hub still uses raises it, in a file of this package:
--   update installation.state set oldest_hub = 230;
alter table installation.state add column oldest_hub integer not null default 0;
