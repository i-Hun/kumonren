-- One snapshot of the ordered visible transcript. The assistant's address
-- is its opening message; its position is after the last recorded correction.
with visible as (
  select m.sequence, coalesce(m.position, m.sequence) as slot, m.body,
         m.copied_answer, m.copied_attachment, m.delivery = 'copied' as copied
  from sessions.message m
  left join sessions.turn opening
    on opening.session_id = m.session_id and opening.message_sequence = m.sequence
  left join sessions.turn target on target.turn_id = m.target_turn_id
  where m.session_id = $1 and not m.turn_only
    and opening.undone_by is null and target.undone_by is null
), edge as (
  select case when not $3::boolean or m.copied_answer is not null then m.sequence
              else reply.after_sequence end as sequence
  from visible m
  left join sessions.delivered_reply reply
    on reply.session_id = $1 and reply.message_sequence = m.sequence
  where m.sequence = $2
)
select m.body, m.copied_attachment, m.copied,
       coalesce(case when m.slot < cutoff.slot or $3 then coalesce(m.copied_answer, reply.body) end, '') as answer,
       coalesce(case when m.slot < cutoff.slot or $3 then reply.turn_id end, '') as answer_turn
from visible m
join edge on true
join visible cutoff on cutoff.sequence = edge.sequence
left join sessions.delivered_reply reply
  on reply.session_id = $1 and reply.after_sequence = m.sequence
where m.slot <= cutoff.slot
order by m.slot;
