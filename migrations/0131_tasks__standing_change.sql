-- Owner: packages/tasks. Applied migrations are never edited; add a new file.

-- What the owner chose when creating a personal card: its attempts may pin one
-- change themselves. The text stays after the pin, so that only such a card
-- publishes without a yes.
alter table tasks.task add column change_standing text;
