-- Whether a card waits for a yes in an allowed channel. Off voids what waits.
with changed as (
  update mattermost.room set approval = $2
  where room_id = $1 and present and allowed_since_ms is not null
  returning room_id
), voided as (
  delete from mattermost.pending_card
  where not $2 and room_id in (select room_id from changed)
)
select room_id from changed;
