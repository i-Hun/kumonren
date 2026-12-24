-- Owner: packages/images. Applied migrations are never edited; add a new file.
create schema images;

-- The images that a turn has shown to its model, as they were at that moment.
-- The history of the turn names an image by `sha256` and never holds its bytes.
create table images.image (
  turn_id text not null,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  media_type text not null
    check (media_type in ('image/png', 'image/jpeg', 'image/webp', 'image/gif')),
  content bytea not null check (octet_length(content) between 1 and 2000000),
  created_at timestamptz not null default clock_timestamp(),
  primary key (turn_id, sha256)
);

-- Images are compressed already.
alter table images.image alter column content set storage external;

create function images.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'images.image is append-only';
end
$$;

create trigger image_is_append_only
before update or delete or truncate on images.image
for each statement execute function images.refuse_change();
