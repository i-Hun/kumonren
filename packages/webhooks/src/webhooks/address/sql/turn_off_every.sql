-- No program hears anything any more. For a restore.
update webhooks.address
set url = null, salt = null
where url is not null;
