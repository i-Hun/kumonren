with detached as (
  update wiki.source set owner_id = '', failed = true, lease = lease + 1
  where owner_id = $1
)
update wiki.version set author = 'erased' where author = $1;
