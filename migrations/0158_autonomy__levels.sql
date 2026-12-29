-- Owner: packages/autonomy. Applied migrations are never edited; add a new file.

-- Three levels: limited (normal before), full and yolo. A person without a row
-- or without a mode has not chosen one and gets the default of the code.
alter table autonomy.person drop constraint person_mode_check;
alter table autonomy.person alter column mode drop not null;

-- Taking the lock of a person also stored `normal`, so the word alone is no
-- choice. It counts as one where the person has changed their settings in the
-- web UI: what they set there was set against Normal.
update autonomy.person set mode = case when exists (
  select 1 from autonomy.change
  where change.person = autonomy.person.person
    and change.session_id = '' and change.web_at is not null
) then 'limited' end
where mode = 'normal';

alter table autonomy.person add constraint person_mode_check
check (mode in ('limited', 'full', 'yolo'));

-- The mode of a conversation is stored only when somebody chose it.
alter table autonomy.conversation drop constraint conversation_mode_check;
update autonomy.conversation set mode = 'limited' where mode = 'normal';
alter table autonomy.conversation add constraint conversation_mode_check
check (mode in ('limited', 'full', 'yolo', 'ask'));
