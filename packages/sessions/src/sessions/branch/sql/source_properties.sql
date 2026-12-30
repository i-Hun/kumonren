-- The source is already locked. A first-party opening or an immutable copy
-- gives evidence for a local address that has no explicit ownership row.
select s.sandbox_name, s.model_name,
       (m.personal_author is not null or m.delivery = 'copied') as browser_origin,
       (exists (select 1 from sessions.message other where other.session_id = s.session_id and other.automated)
        or exists (select 1 from sessions.turn t where t.session_id = s.session_id and starts_with(t.turn_id, $2))
        or exists (select 1 from sessions.machine_choice c where c.session_id = s.session_id)
        -- Comparisons require top-level deltas, while personal answers have
        -- only text. This still identifies a comparison after reports are off.
        -- In an answer with hub notes, the first array item is the answer.
        or exists (
          select 1
          from sessions.turn t
          join sessions.answer a on a.turn_id = t.turn_id
          cross join lateral (
            select case when pg_input_is_valid(a.body, 'jsonb') then a.body::json end as value
          ) stored
          cross join lateral (
            select case when json_typeof(stored.value) = 'array'
                        and json_typeof(stored.value -> 0) = 'string'
                        and pg_input_is_valid(stored.value ->> 0, 'jsonb')
                        then (stored.value ->> 0)::json
                        else stored.value end as value
          ) answer
          where t.session_id = s.session_id
            and json_typeof(answer.value -> 'deltas') = 'array'
        )) as restricted
from sessions.session s
join sessions.message m on m.session_id = s.session_id and m.sequence = 1
where s.session_id = $1;
