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

-- An imported account that never wrote may be a number of either chat. It must
-- not become the account of a stranger, so its person links it again.
delete from mattermost.account a
where a.mattermost_user_id ~ '^[0-9]{1,16}$'
  and mattermost.surface_of(a.mattermost_user_id) = 'telegram'
  and not exists (
    select from mattermost.post p
    where p.mattermost_user_id = a.mattermost_user_id
      and p.post_id ~ '^-?[0-9]+-g?[0-9]+$'
  );

alter table mattermost.account add column surface text;
update mattermost.account set surface = mattermost.surface_of(mattermost_user_id);
alter table mattermost.account
  alter column surface set not null,
  drop constraint account_pkey,
  drop constraint account_person_id_key,
  add primary key (surface, mattermost_user_id),
  add unique (surface, person_id);

alter table mattermost.imported_account add column surface text;
update mattermost.imported_account
set surface = mattermost.surface_of(mattermost_user_id);
alter table mattermost.imported_account
  alter column surface set not null,
  drop constraint imported_account_pkey,
  add primary key (surface, mattermost_user_id, person_id);

alter table mattermost.post add column surface text;
update mattermost.post set surface = case
  when post_id ~ '^wa-' then 'whatsapp'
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

alter table mattermost.room add column surface text;
update mattermost.room set surface = mattermost.surface_of(room_id);
alter table mattermost.room alter column surface set not null;

drop function mattermost.surface_of(text);

-- Each chat has a pass of its own, so a slow one holds up no other. A lease
-- lasts a minute at most.
delete from mattermost.pass;
alter table mattermost.pass
  drop column only_one,
  add column surface text primary key;
