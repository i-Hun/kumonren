-- Owner: packages/delegation. An opening may be recovered without the lead's
-- original signed call. Only splits admitted before this change lack a model.
alter table delegation.split
  add column lead_model text check (lead_model <> '');
