-- The proposals, shares, retirements, imports and curator records of one scope.
-- Names the digests of the proposed texts.
with shares as (
  delete from skill_hub.access where scope = $1
),
retirements as (
  delete from skill_hub.agent_retirement where scope = $1
),
package_skills as (
  delete from skill_hub.package_skill where scope = $1
),
packages as (
  delete from skill_hub.package where scope = $1
),
archived as (
  delete from skill_hub.archive where scope = $1
),
uses as (
  delete from skill_hub.skill_use where scope = $1
),
exclusions as (
  delete from skill_hub.curator_exclusion where scope = $1
),
settings as (
  delete from skill_hub.curator_setting
  where owner = regexp_replace($1, '^personal/', 'person/')
),
runs as (
  delete from skill_hub.curator_run where scope = $1
)
delete from skill_hub.proposal
where scope = $1 or from_scope = $1
returning sha256;
