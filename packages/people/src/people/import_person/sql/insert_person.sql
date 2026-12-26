-- A person whom another platform knew. They are not let in ($5 is whether that
-- platform had shut them out): the sign-in decides that, as for anybody new.
-- Someone who is here already stays as they are.
insert into people.person (id, issuer, subject, name, admitted_at, disabled_at)
values ($1, $2, $3, $4, null, case when $5 then clock_timestamp() end)
on conflict (issuer, subject) do nothing;
