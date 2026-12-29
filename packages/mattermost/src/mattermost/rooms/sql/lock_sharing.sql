-- The lock order is sharing, then room, then the queued or recent posts.
select only_row from mattermost.sharing where only_row for share;
