-- Marks that the bot reads, and tells the floor of the restore.
with marked as (
  update mattermost.restored set served = true where not served
)
select floor_ms from mattermost.restored;
