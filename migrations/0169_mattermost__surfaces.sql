-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- An installation may have several chats. An id is unique within its chat only:
-- a number is an account of Telegram and may be a phone of WhatsApp too.
-- `surface` is `mattermost`, `slack`, `telegram`, `discord`, `teams` or
-- `whatsapp`.

-- Until now nothing named the one chat, but each writes its ids in its own way.
create function mattermost.surface_of(id text) returns text
language sql stable as $$
  select case
    when exists (
      select from mattermost.whatsapp_chat w where w.channel_id = id
    ) then 'whatsapp'
    when id ~ '^[A-Z]{2}\.' then 'whatsapp'
    when id ~ '^[0-9]{17,20}(:|$)' then 'discord'
    when id ~ '^-?[0-9]+(:|$)' then 'telegram'
    when id ~ '^[A-Z][A-Z0-9]+(:|$)' then 'slack'
    when id ~ '^teams-' then 'teams'
    when id ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then 'teams'
    else 'mattermost'
  end
$$;

-- A number is a Telegram account or a phone of WhatsApp. Only a post of the
-- account or a WhatsApp chat with it says which; what else the installation
-- holds says nothing about this link. Without one, or with one of each, it
-- stays as `unknown`: nothing is sent to it, and its person links it again.
create function mattermost.surface_of_account(id text) returns text
language sql stable as $$
  select case
    when id !~ '^[0-9]{1,16}$' then mattermost.surface_of(id)
    else (
      select case
        when telegram and not whatsapp then 'telegram'
        when whatsapp and not telegram then 'whatsapp'
        else 'unknown'
      end
      from (
        select
          exists (
            select from mattermost.post p
            where p.mattermost_user_id = id
              and p.post_id ~ '^-?[0-9]+-g?[0-9]+$'
          ) as telegram,
          exists (
            select from mattermost.post p
            where p.mattermost_user_id = id and p.post_id ~ '^wa-'
          ) or exists (
            select from mattermost.whatsapp_chat w where w.channel_id = id
          ) as whatsapp
      ) evidence
    )
  end
$$;

alter table mattermost.account add column surface text;
update mattermost.account
set surface = mattermost.surface_of_account(mattermost_user_id);
alter table mattermost.account
  alter column surface set not null,
  drop constraint account_pkey,
  drop constraint account_person_id_key,
  add primary key (surface, mattermost_user_id),
  add unique (surface, person_id);

-- An imported link that is remembered blocks a later import of it, so one that
-- is still there as `unknown` is forgotten, and one that its person removed
-- stays removed on both chats.
alter table mattermost.imported_account add column surface text;
alter table mattermost.imported_account drop constraint imported_account_pkey;
update mattermost.imported_account
set surface = mattermost.surface_of_account(mattermost_user_id);
insert into mattermost.imported_account (surface, mattermost_user_id, person_id)
select 'whatsapp', i.mattermost_user_id, i.person_id
from mattermost.imported_account i
where i.surface = 'unknown' and not exists (
  select from mattermost.account a
  where a.mattermost_user_id = i.mattermost_user_id and a.person_id = i.person_id
);
delete from mattermost.imported_account i
where i.surface = 'unknown' and exists (
  select from mattermost.account a
  where a.mattermost_user_id = i.mattermost_user_id and a.person_id = i.person_id
);
update mattermost.imported_account set surface = 'telegram'
where surface = 'unknown';
alter table mattermost.imported_account
  alter column surface set not null,
  add primary key (surface, mattermost_user_id, person_id);

alter table mattermost.post add column surface text;
update mattermost.post set surface = case
  when post_id ~ '^wa-' then 'whatsapp'
  when post_id ~ '^-?[0-9]+-g?[0-9]+$' then 'telegram'
  else mattermost.surface_of(mattermost_user_id)
end;
alter table mattermost.post
  alter column surface set not null,
  drop constraint post_pkey,
  add primary key (surface, post_id);

alter table mattermost.channel add column surface text;
update mattermost.channel set surface = mattermost.surface_of(channel_id);
alter table mattermost.channel
  alter column surface set not null,
  drop constraint channel_pkey,
  add primary key (surface, channel_id);

alter table mattermost.hold add column surface text;
update mattermost.hold set surface = mattermost.surface_of(channel_id);
alter table mattermost.hold
  alter column surface set not null,
  drop constraint hold_pkey,
  add primary key (surface, channel_id);

alter table mattermost.delivered_post add column surface text;
update mattermost.delivered_post set surface = mattermost.surface_of(channel_id);
alter table mattermost.delivered_post
  alter column surface set not null,
  drop constraint slack_post_pkey,
  add primary key (surface, post_id);
drop index mattermost.delivered_post_channel;
create index delivered_post_channel
  on mattermost.delivered_post (surface, channel_id, received_ms);

-- The other tables of shared channels name a room by its id alone, so an id
-- stays with the one chat that recorded it first: no other chat changes that
-- room, and no chat takes the id for a direct channel. The chats write their
-- ids in ways of their own, so this is not expected to happen.
alter table mattermost.room add column surface text;
update mattermost.room set surface = mattermost.surface_of(room_id);
alter table mattermost.room alter column surface set not null;

drop function mattermost.surface_of_account(text);
drop function mattermost.surface_of(text);

-- Each chat has a pass of its own, so a slow one holds up no other. A lease
-- lasts a minute at most.
delete from mattermost.pass;
alter table mattermost.pass
  drop column only_one,
  add column surface text primary key;
