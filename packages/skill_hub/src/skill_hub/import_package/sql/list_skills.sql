select package_id, name, version, sha256
from skill_hub.package_skill
where package_id = any($1::text[])
order by name
