-- Adds an image to a turn that the caller has locked.
insert into images.image (turn_id, sha256, media_type, content)
values ($1, $2, $3, $4);
