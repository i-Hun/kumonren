-- The same value, sealed again. Not a save: the revision stays, and a save
-- meanwhile wins.
update installation.setting set value = $3
where name = $1 and value = $2 and sealed
returning name;
