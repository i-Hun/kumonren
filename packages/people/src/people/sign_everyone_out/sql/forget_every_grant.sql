-- The token of a backup may be spent. That somebody withdrew theirs stays.
delete from people.background_grant where sealed is not null;
