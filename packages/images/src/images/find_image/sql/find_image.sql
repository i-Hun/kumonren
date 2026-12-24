-- One image of a turn.
select media_type, content
from images.image
where turn_id = $1 and sha256 = $2;
