select
  p.id as person_id,
  p.issuer,
  p.subject,
  p.name,
  p.disabled_at is not null as disabled,
  p.admitted_at is not null as admitted,
  floor(extract(epoch from clock_timestamp() - s.started_at))::integer as age,
  floor(extract(epoch from clock_timestamp() - s.seen_at))::integer as idle,
  floor(extract(epoch from clock_timestamp() - s.confirmed_at))::integer as unconfirmed,
  s.refresh_token
from people.browser_session s
join people.person p on p.id = s.person_id
where s.id = $1;
