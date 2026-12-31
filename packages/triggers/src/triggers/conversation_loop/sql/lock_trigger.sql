-- The same lock orders intake, cancellation, firing and loop resolution.
select id from triggers.trigger where id = $1 for update;
