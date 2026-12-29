insert into wiki.evidence(scope, record_id, source, body, memory_revision, source_at)
values ($1, $2, left($3::text, 10) || ' memory:' || $2::text, $4, $3,
        $3::text::timestamp at time zone 'UTC')
on conflict (scope, session_id, sequence, record_id) do nothing;
