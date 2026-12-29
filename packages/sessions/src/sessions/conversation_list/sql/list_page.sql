-- `$1` relies on the unnamed statements of pgo: they are planned with its
-- value. A named one would read every session and need two queries instead.
--
-- One page of conversations by the time of the last message, newest first:
-- only the sessions $2, or with $1 every session except them. Only sessions
-- before the position $3, $4 are taken. The time is compared as the integer
-- that the caller gets. A removed conversation has no message after its
-- removal, and a session without a message is none. With $6 only those with a
-- turn that runs.
with page as (
  select s.session_id, s.title, t.micros
  from sessions.session s
  -- last_sequence stays allocated even if erasure deleted the last correction.
  cross join lateral (
    select (extract(epoch from m.created_at) * 1000000)::bigint as micros
    from sessions.message m
    where m.session_id = s.session_id and m.sequence > s.removed_through
    order by m.sequence desc
    limit 1
  ) t
  where s.last_sequence > s.removed_through
    and (($1::boolean and s.session_id <> all($2::text[]))
      or (not $1::boolean and s.session_id = any($2::text[])))
    and (t.micros, s.session_id) < ($3::bigint, $4::text)
    and (not $6::boolean or exists (
      select 1 from sessions.turn running
      where running.session_id = s.session_id and running.state = 'running'))
  order by t.micros desc, s.session_id desc
  limit $5
)
-- Of the first message only its beginning after blank characters is read: the
-- same characters as in `title.gleam`.
select page.session_id, page.title, page.micros,
  left(ltrim(opening.body, E' \t\n\u000b\f\r\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u200b\u200e\u200f\u2028\u2029\u202a\u202b\u202c\u202d\u202e\u202f\u205f\u2060\u2066\u2067\u2068\u2069\u3000\ufeff'), 1000) as opening
from page
join sessions.message opening
  on opening.session_id = page.session_id and opening.sequence = 1
order by page.micros desc, page.session_id desc;
