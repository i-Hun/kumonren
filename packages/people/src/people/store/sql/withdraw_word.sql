-- The provider refused the person. While another session of theirs lives, it asks
-- for itself.
update people.person
set confirmed_at = null
where id = $1
  and not exists (
    select 1 from people.browser_session
    where person_id = $1
      and started_at > clock_timestamp() - make_interval(secs => $2)
      and seen_at > clock_timestamp() - make_interval(secs => $3)
  );
