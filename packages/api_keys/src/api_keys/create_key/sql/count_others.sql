-- The keys of an owner that work now, without the one of this request.
select count(*) as found
from api_keys.program_key
where owner = $1
  and request_key <> $2
  and revoked_at is null
  and expires_at > now();
