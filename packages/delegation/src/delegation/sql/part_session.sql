-- The conversation of the executor of a card, none for a card that no turn split off.
select session_id from delegation.part where task_id = $1;
