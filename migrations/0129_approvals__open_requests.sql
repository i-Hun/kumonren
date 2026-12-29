-- Owner: packages/approvals. Applied migrations are never edited; add a new file.

-- A hub with a chat looks for open questions at every pass of the bot.
create index request_open on approvals.request (expires_at)
  where state = 'open';
