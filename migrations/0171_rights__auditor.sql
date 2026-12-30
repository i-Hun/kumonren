-- Owner: packages/rights. Applied migrations are never edited; add a new file.

-- An auditor reads how the company is managed and changes nothing. The role is
-- only for the whole company. Rows that are there already keep their meaning.
alter table rights.role_change
  drop constraint role_is_known,
  add constraint role_is_known check (role in ('member', 'lead', 'auditor')),
  add constraint only_the_company_has_auditors
    check (scope = 'company' or role <> 'auditor');
