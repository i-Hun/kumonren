-- An identity that cannot pick up any role saved by another test run.
select gen_random_uuid()::text as id;
