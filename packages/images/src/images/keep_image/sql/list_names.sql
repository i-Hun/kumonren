-- The names of the images of a turn.
select sha256
from images.image
where turn_id = $1;
