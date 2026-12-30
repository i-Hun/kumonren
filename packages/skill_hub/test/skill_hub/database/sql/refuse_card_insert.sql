-- The fixture still allows all reads, but no new card passes this constraint.
alter table skill_hub.card
  add constraint fixture_refuses_card check (false) not valid;
