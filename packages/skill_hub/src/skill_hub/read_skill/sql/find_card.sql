-- The card of a text that passed the check.
select name, description
from skill_hub.card
where sha256 = $1;
