-- Count even a released claim. An executor that has not ended is not late.
select claim_number > 0 as claimed,
       (finished_at >= $2::text::timestamptz) is true as late
from sessions.turn
where turn_id = $1;
