-- The cards of those texts that passed the check.
select sha256, name, description
from skill_hub.card
where sha256 = any($1);
