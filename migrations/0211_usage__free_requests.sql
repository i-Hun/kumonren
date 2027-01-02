-- Owner: packages/usage. Applied migrations are never edited; add a new file.

-- A model of one's own may cost nothing: its requests hold and charge nothing.
alter table usage.reservation drop constraint reservation_maximum_micro_check;
alter table usage.reservation add check (maximum_micro >= 0);
alter table usage.charge drop constraint charge_cost_micro_check;
alter table usage.charge add check (cost_micro >= 0);
