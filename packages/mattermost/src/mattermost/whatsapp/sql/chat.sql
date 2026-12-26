-- Where to write, and whether the account wrote less than `$2` milliseconds ago.
select
  phone,
  written_ms
    > (extract(epoch from clock_timestamp()) * 1000)::bigint - $2::bigint
    as is_open
from mattermost.whatsapp_chat
where channel_id = $1;
