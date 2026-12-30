insert into agent_distribution.installation as current (
  owner, name, source, commit_id, reviewed, approval, revision, entries
) values ($1, $2, $3, $4, $5, $6, $7, $8)
on conflict (owner) do update set
  commit_id = excluded.commit_id,
  reviewed = excluded.reviewed,
  approval = excluded.approval,
  revision = excluded.revision,
  entries = excluded.entries
where current.name = excluded.name and current.source = excluded.source
  and current.revision + 1 = excluded.revision
returning revision;
