-- An arrival between poll and write stays unread. The caller compares the
-- entire returned prefix with the journal batch and rolls back on mismatch.
with delivered as (
  update sessions.message set journal_key = $2
  where target_turn_id = $1 and journal_key is null and sequence <= $3
  returning sequence, body
)
select sequence, body from delivered order by sequence;
