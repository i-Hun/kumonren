//// The table of rights, and that both questions about it give one answer.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import rights/domain.{
  Auditor, Company, Denied, Held, Lead, Member, NotFound, Personal, Publish,
  Team, Use, Write,
}

const actions = [Use, Write, Publish]

fn answers(
  held: List(domain.Held),
  scope: domain.Scope,
) -> List(Result(Nil, domain.Refusal)) {
  list.map(actions, domain.allows("ann", held, scope, _))
}

const hidden = [Error(NotFound), Error(NotFound), Error(NotFound)]

pub fn a_person_does_everything_with_their_own_things_test() -> Nil {
  assert answers([], Personal("ann")) == [Ok(Nil), Ok(Nil), Ok(Nil)]
}

pub fn nobody_sees_the_things_of_another_person_test() -> Nil {
  let administrator = [Held(Company, Lead), Held(Team("a"), Lead)]
  assert answers([], Personal("bob")) == hidden
  assert answers(administrator, Personal("bob")) == hidden
}

pub fn a_role_counts_only_in_its_own_team_test() -> Nil {
  let member = [Held(Team("a"), Member)]
  let lead = [Held(Team("a"), Lead)]
  assert answers(member, Team("a")) == [Ok(Nil), Ok(Nil), Error(Denied)]
  assert answers(lead, Team("a")) == [Ok(Nil), Ok(Nil), Ok(Nil)]
  assert answers(member, Team("b")) == hidden
  assert answers(lead, Team("b")) == hidden
  assert answers(lead, Company) == [Ok(Nil), Error(Denied), Error(Denied)]
}

pub fn an_administrator_does_not_look_into_a_team_test() -> Nil {
  let administrator = [Held(Company, Lead)]
  assert answers(administrator, Company) == [Ok(Nil), Ok(Nil), Ok(Nil)]
  assert answers(administrator, Team("a")) == hidden
}

/// The list of scopes goes to the registry, the check to a single step. If they
/// disagreed, a person could see what they may not use.
pub fn the_list_and_the_check_agree_test() -> Nil {
  let roles = [None, Some(Member), Some(Lead)]
  use a <- list.each(roles)
  use b <- list.each(roles)
  use company <- list.each([None, Some(Lead), Some(Auditor)])
  let held =
    list.filter_map(
      [#(Team("a"), a), #(Team("b"), b), #(Company, company)],
      fn(pair) {
        case pair.1 {
          Some(role) -> Ok(Held(pair.0, role))
          None -> Error(Nil)
        }
      },
    )
  use action <- list.each(actions)
  let everywhere = [
    Personal("ann"),
    Personal("bob"),
    Company,
    Team("a"),
    Team("b"),
    Team("c"),
  ]
  assert domain.scopes("ann", held, action)
    == list.filter(everywhere, fn(scope) {
      domain.allows("ann", held, scope, action) == Ok(Nil)
    })
}

pub fn the_teams_are_listed_by_name_test() -> Nil {
  let held = [Held(Team("b"), Lead), Held(Team("a"), Lead)]
  assert domain.scopes("ann", held, Publish)
    == [Personal("ann"), Team("a"), Team("b")]
}

pub fn a_scope_keeps_its_text_test() -> Nil {
  use #(scope, text) <- list.each([
    #(Company, "company"),
    #(Team("finance-2"), "team/finance-2"),
    #(Personal("a_B-9"), "personal/a_B-9"),
  ])
  assert domain.scope_to_text(scope) == text
  assert domain.scope_from_text(text) == Ok(scope)
}

pub fn a_text_that_is_no_scope_is_absent_test() -> Nil {
  use text <- list.each([
    "", "Company", "company/", "team/", "team/A", "team/a/b", "personal/",
    "personal/a/b", "personal/a b", "other/a",
  ])
  assert domain.scope_from_text(text) == Error(NotFound)
}

pub fn who_changes_roles_test() -> Nil {
  let lead = [Held(Team("a"), Lead)]
  let member = [Held(Team("a"), Member)]
  let administrator = [Held(Company, Lead)]
  let both = [Held(Team("a"), Member), Held(Company, Lead)]
  assert domain.manages(lead, Team("a"), presence: domain.Exists) == Ok(Nil)
  assert domain.manages(administrator, Team("a"), presence: domain.Exists)
    == Ok(Nil)
  assert domain.manages(both, Team("a"), presence: domain.Exists) == Ok(Nil)
  assert domain.manages(administrator, Company, presence: domain.Exists)
    == Ok(Nil)
  assert domain.manages(member, Team("a"), presence: domain.Exists)
    == Error(Denied)
  assert domain.manages(lead, Company, presence: domain.Exists) == Error(Denied)
  assert domain.manages(lead, Team("b"), presence: domain.Exists)
    == Error(NotFound)
  assert domain.manages([], Team("a"), presence: domain.Exists)
    == Error(NotFound)
  assert domain.manages(administrator, Team("b"), presence: domain.Missing)
    == Error(NotFound)
  assert domain.manages(administrator, Personal("ann"), presence: domain.Exists)
    == Error(NotFound)
}

fn change(
  last: Option(domain.Change),
  role: Option(domain.Role),
  seen: Int,
) -> Result(domain.Outcome, domain.Refusal) {
  domain.change(last, role:, seen:, person: "ann")
}

pub fn a_change_follows_the_one_that_the_person_saw_test() -> Nil {
  let by = fn(number, role, person) {
    Some(domain.Change(number:, role:, changed_by: person))
  }
  assert change(None, Some(Member), 0) == Ok(domain.Done)
  assert change(by(1, Some(Member), "bob"), Some(Lead), 1) == Ok(domain.Done)
  assert change(by(1, Some(Member), "bob"), Some(Lead), 0)
    == Error(domain.RoleChanged)
  // Nothing to change, and the repeat of a change that is stored.
  assert change(None, None, 0) == Ok(domain.Repeated)
  assert change(by(1, Some(Lead), "ann"), Some(Lead), 0) == Ok(domain.Repeated)
  assert change(by(1, Some(Lead), "bob"), Some(Lead), 0)
    == Error(domain.RoleChanged)
  // A late repeat does not give back what was taken away since.
  assert change(by(2, None, "bob"), Some(Lead), 0) == Error(domain.RoleChanged)
}

pub fn the_last_administrator_stays_test() -> Nil {
  let keeps = domain.keeps_administrator
  assert keeps(["ann"], Company, "ann", None) == Error(domain.LastAdministrator)
  assert keeps(["ann"], Company, "ann", Some(Auditor))
    == Error(domain.LastAdministrator)
  assert keeps(["ann", "bob"], Company, "ann", None) == Ok(Nil)
  assert keeps(["ann", "bob"], Company, "ann", Some(Auditor)) == Ok(Nil)
  assert keeps(["ann"], Company, "bob", Some(Lead)) == Ok(Nil)
  assert keeps(["ann"], Team("a"), "ann", None) == Ok(Nil)
}

/// Every right of a person with the role is the right of the same person without
/// it, except for reading the roles.
pub fn an_auditor_reads_the_management_and_gets_no_other_right_test() -> Nil {
  let auditor = Held(Company, Auditor)
  use own <- list.each([
    [],
    [Held(Team("a"), Member)],
    [Held(Team("a"), Lead)],
  ])
  let held = [auditor, ..own]
  use scope <- list.each([
    Personal("ann"),
    Personal("bob"),
    Company,
    Team("a"),
    Team("b"),
  ])
  assert answers(held, scope) == answers(own, scope)
  use presence <- list.each([domain.Exists, domain.Missing])
  assert result.is_ok(domain.manages(held, scope, presence:))
    == result.is_ok(domain.manages(own, scope, presence:))
  assert domain.administers(held) == Error(Denied)
  let shown = case scope {
    Company | Team(_) -> presence == domain.Exists
    Personal(_) -> False
  }
  assert result.is_ok(domain.sees_roles(held, scope, presence:)) == shown
  assert domain.sees_roles(own, scope, presence:)
    == domain.manages(own, scope, presence:)
}

pub fn only_the_company_has_auditors_test() -> Nil {
  assert domain.check_role(Company, Some(Auditor)) == Ok(Nil)
  assert domain.check_role(Team("a"), Some(Auditor))
    == Error(domain.Invalid("role"))
}
