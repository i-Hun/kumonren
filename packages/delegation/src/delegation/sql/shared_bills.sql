-- A split shares the lead's bill with the first attempt of each part.
-- Closing a call or erasing its text does not change who paid.
select
  exists (select 1 from delegation.part where task_id = $1) as is_part,
  array(
    select distinct lead_turn_id from delegation.split
    where lead_turn_id = any($2::text[])
  ) as leads;
