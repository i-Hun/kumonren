-- Whether the commit of this transaction waits for the disk.
select current_setting('synchronous_commit') as mode;
