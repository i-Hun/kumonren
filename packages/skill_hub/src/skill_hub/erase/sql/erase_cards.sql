-- The cards of these texts, unless a proposal still shows one.
delete from skill_hub.card c
where c.sha256 = any($1::text[])
  and not exists (
    select 1 from skill_hub.proposal p where p.sha256 = c.sha256
  );
