-- The newest summary of a turn, and its newest $2 replies with what became of
-- their calls. A long result comes without its middle. PostgreSQL cannot take
-- apart JSON with a null character, so such a row comes whole.
with summary as (
  select sequence
  from history.event
  where turn_id = $1 and kind = 'checkpoint'
    and strpos(body, '"change":"summarized"') > 0
  order by sequence desc
  limit 1
), reply as (
  select sequence
  from history.event
  where turn_id = $1 and kind = 'model_reply'
  order by sequence desc
  limit $2
)
select sequence, kind,
       case when kind = 'tool_result' and length(body) > 8000 and strpos(body, '\u0000') = 0
            then jsonb_set(body::jsonb, '{content}', to_jsonb(
                   left(body::jsonb ->> 'content', 2000) || right(body::jsonb ->> 'content', 2000)
                 ))::text
            else body end as body
from history.event
where turn_id = $1
  and (sequence = (select sequence from summary)
       or kind in ('model_reply', 'tool_result', 'call_started', 'call_held')
       and sequence >= (select min(sequence) from reply))
order by sequence;
