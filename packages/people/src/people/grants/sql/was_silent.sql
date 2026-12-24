-- Why a turn was refused: true when the provider gave no answer to the last
-- question about this person, or to one about anybody a moment ago. The clock is
-- the one that wrote both times.
select
  exists (
    select 1 from people.background_grant
    where silent_at > clock_timestamp() - make_interval(secs => $2)
  )
  or exists (
    select 1 from people.background_grant
    where person_id = $1 and silent_at >= asking_since
  ) as silent;
