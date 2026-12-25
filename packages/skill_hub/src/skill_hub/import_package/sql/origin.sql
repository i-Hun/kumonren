-- Where a version came from, if an import made it.
select p.kind, p.url, p.commit_id, p.path, p.sha256, s.sha256 as draft_sha256
from skill_hub.package_skill s
join skill_hub.package p on p.id = s.package_id
where s.scope = $1 and s.name = $2 and s.version = $3
