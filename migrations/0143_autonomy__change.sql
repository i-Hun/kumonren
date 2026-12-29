-- Owner: packages/autonomy. Applied migrations are never edited; add a new file.

-- What the words of a person in the chat may no longer do. `session_id`
-- is empty for a change of the settings of the person, which counts everywhere.
create table autonomy.change (
  person text not null,
  session_id text not null,
  -- The last message of the person that has set a mode here.
  used_sequence bigint not null default 0,
  -- When the person last changed autonomy in the web UI.
  web_at timestamptz,
  primary key (person, session_id)
);

create index change_of_session on autonomy.change (session_id);
