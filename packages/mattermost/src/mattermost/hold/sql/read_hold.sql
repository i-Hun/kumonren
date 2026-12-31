select reason = 'sign_in' as for_sign_in, seen_ms
from mattermost.hold
where surface = $1 and channel_id = $2;
