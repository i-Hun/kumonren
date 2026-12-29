-- A test sees whether a text got a card.
select count(*) as found
from skill_hub.card
where sha256 = $1;
