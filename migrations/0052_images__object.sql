-- Owner: packages/images. Applied migrations are never edited; add a new file.
-- The content of an image leaves the database for the bucket, and an image leaves
-- with its turn (ADR-0072). SQL cannot take the content there. Only a turn that
-- runs right now could still use these images.
drop trigger image_is_append_only on images.image;
delete from images.image;
alter table images.image drop column content;
-- The name in the bucket.
alter table images.image add column object text not null unique;

create or replace function images.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'an image is never changed, only deleted';
end
$$;

create trigger image_never_changes
before update on images.image
for each statement execute function images.refuse_change();
