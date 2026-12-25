-- One image of a turn.
select media_type, object
from images.image
where turn_id = $1 and sha256 = $2;
