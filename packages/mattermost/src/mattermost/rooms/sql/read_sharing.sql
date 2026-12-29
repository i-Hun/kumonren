-- Since when shared chats are on.
select enabled_since_ms from mattermost.sharing where enabled_since_ms is not null;
