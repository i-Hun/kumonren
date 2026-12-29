-- Only the last reply and changes to its calls. PostgreSQL cannot extract a
-- JSON field in the presence of a null character; let the journal decoder
-- read those rows intact. Otherwise leave the tool output in the database.
select sequence, kind, (extract(epoch from created_at) * 1000000)::bigint as at_us,
       case when kind = 'tool_result' and strpos(body, '\u0000') = 0
            then json_build_object('call_id', body::json -> 'call_id', 'content', '')::text
            else body end as body
from history.event
where turn_id = $1
  and kind in ('model_reply', 'call_started', 'call_held', 'tool_result')
  and sequence >= (
    select max(sequence) from history.event
    where turn_id = $1 and kind = 'model_reply'
  )
order by sequence;
