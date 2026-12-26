-- The proposals, shares and imports of one scope. Names the digests of the
-- proposed texts.
with shares as (
  delete from skill_hub.access where scope = $1
),
package_skills as (
  delete from skill_hub.package_skill where scope = $1
),
packages as (
  delete from skill_hub.package where scope = $1
)
delete from skill_hub.proposal
where scope = $1 or from_scope = $1
returning sha256;
