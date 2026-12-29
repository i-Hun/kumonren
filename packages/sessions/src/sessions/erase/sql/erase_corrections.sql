-- Never erase the other member's opening, answer, or unrelated messages.
with removed as (
  delete from sessions.message m using unnest($1::text[], $2::bigint[]) as sent(session_id, sequence)
  where m.session_id = sent.session_id and m.sequence = sent.sequence
    and m.request_key like 'task-comment/%'
  returning m.session_id, m.target_turn_id, m.journal_key
), summaries as (
  delete from sessions.summary where session_id in (
    select session_id from removed where journal_key is not null
  )
)
select distinct target_turn_id as turn_id from removed where journal_key is not null;
