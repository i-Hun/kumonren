-- Pin names the card. Readers without a card must detect a second live pin,
-- never choose one by order. A standing card is found only by its name. The
-- worker belongs to the current attempt.
select t.task_id, coalesce(t.change_operation, '') as change_operation,
  coalesce(t.change_version, 0) as change_version, t.change_state,
  coalesce(t.change_standing, '') as change_standing,
  c.worker_id, c.model
from tasks.task t
join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
where t.board_id = $1
  and case when $2::text = ''
    then t.change_operation is not null and t.change_standing is null
    else t.task_id = $2
      and (t.change_operation is not null or t.change_standing is not null)
    end
  and t.status = 'running' and t.lease_until > clock_timestamp()
limit 2;
