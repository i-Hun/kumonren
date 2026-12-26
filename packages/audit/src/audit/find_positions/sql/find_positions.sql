-- How far the journal of each of these turns goes. One question for all of
-- them; a turn without events has no row.
select
  turn_id,
  last_sequence,
  final_sequence
from audit.turn_counter
where turn_id = any($1);
