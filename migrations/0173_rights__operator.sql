-- Owner: packages/rights. Applied migrations are never edited; add a new file.

-- An operator runs the technical side of the installation and changes nobody's
-- rights. The role is only for the whole company. Rows that are there already
-- keep their meaning.
alter table rights.role_change
  drop constraint role_is_known,
  drop constraint only_the_company_has_auditors,
  add constraint role_is_known
    check (role in ('member', 'lead', 'auditor', 'operator')),
  add constraint only_the_company_has_auditors
    check (scope = 'company' or role not in ('auditor', 'operator'));
