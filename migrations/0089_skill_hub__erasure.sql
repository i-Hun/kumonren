-- Owner: packages/skill_hub. Applied migrations are never edited; add a new file.
-- Records are still never changed. Erasure deletes those of the own skills of a
-- person (ADR-0103).

drop trigger card_is_append_only on skill_hub.card;

create trigger card_is_append_only
before update or truncate on skill_hub.card
for each statement execute function skill_hub.refuse_change();

drop trigger access_is_append_only on skill_hub.access;

create trigger access_is_append_only
before update or truncate on skill_hub.access
for each statement execute function skill_hub.refuse_change();

drop trigger proposal_is_never_removed on skill_hub.proposal;

create trigger proposal_is_never_removed
before truncate on skill_hub.proposal
for each statement execute function skill_hub.refuse_change();

drop trigger package_is_append_only on skill_hub.package;

create trigger package_is_append_only
before update or truncate on skill_hub.package
for each statement execute function skill_hub.refuse_change();

drop trigger package_skill_is_append_only on skill_hub.package_skill;

create trigger package_skill_is_append_only
before update or truncate on skill_hub.package_skill
for each statement execute function skill_hub.refuse_change();
