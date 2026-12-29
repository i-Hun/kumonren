select reason = 'sign_in' as for_sign_in, seen_ms
from mattermost.hold
where channel_id = $1;
