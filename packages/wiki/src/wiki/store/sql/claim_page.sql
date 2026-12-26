-- Makes the page of this subject, or locks the one that is there.
insert into wiki.page (id, scope, kind, agent, subject_digest, title, version, deleted)
values ($1, $2, $3, $4, $5, $6, 0, false)
on conflict (scope, kind, agent, subject_digest)
do update set version = wiki.page.version
returning id, title, version, deleted;
