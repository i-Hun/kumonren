-- Claims, completions, and Stop all lock the parent before the turn.
select s.session_id from sessions.session s
where s.session_id = any($1::text[])
order by s.session_id for update;
