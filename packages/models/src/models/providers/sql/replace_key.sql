-- The same key under another secret of the vault. The settings stay as they are.
update models.provider set sealed_key = $3
where name = $1 and sealed_key = $2
returning name;
