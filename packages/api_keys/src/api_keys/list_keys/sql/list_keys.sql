-- An empty owner means everybody.
select id, owner, name, access, created_by,
  floor(extract(epoch from created_at))::bigint as created_at,
  floor(extract(epoch from expires_at))::bigint as expires_at,
  revoked_at is null and expires_at > clock_timestamp() as live
from api_keys.key
where $1 = '' or owner = $1
order by key.created_at desc, id;
