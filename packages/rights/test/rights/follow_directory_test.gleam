//// What the company directory changes in the roles of one person. Pure.

import gleam/option.{None, Some}
import rights/domain.{
  Company, Gone, Held, Lead, Member, Now, RoleWrite, Team, Wants,
}

const by = "directory"

fn follow(
  now: List(domain.Now),
  directory: domain.Directory,
  administrators: List(String),
) -> List(domain.RoleWrite) {
  domain.follow(now, directory, member: "ann", administrators:, by:)
}

pub fn a_new_role_is_written_and_the_higher_of_two_counts_test() -> Nil {
  let wants =
    Wants([
      Held(Team("a"), Member),
      Held(Team("a"), Lead),
      Held(Team("a"), Member),
    ])
  assert follow([], wants, []) == [RoleWrite(Team("a"), Some(Lead), 1)]
}

pub fn a_role_that_is_there_already_is_not_written_again_test() -> Nil {
  let now = [Now(Team("a"), Some(Member), "eve", 1)]
  assert follow(now, Wants([Held(Team("a"), Member)]), []) == []
}

pub fn only_what_the_directory_gave_is_taken_away_test() -> Nil {
  let now = [
    Now(Team("a"), Some(Member), by, 3),
    Now(Team("b"), Some(Lead), "eve", 1),
    Now(Team("c"), None, by, 2),
  ]
  assert follow(now, Wants([]), []) == [RoleWrite(Team("a"), None, 4)]
}

pub fn a_member_group_does_not_lower_a_lead_whom_a_person_appointed_test() -> Nil {
  let wants = Wants([Held(Team("a"), Member)])
  assert follow([Now(Team("a"), Some(Lead), "eve", 2)], wants, []) == []
  // A lead whom the directory made follows its groups in both directions.
  assert follow([Now(Team("a"), Some(Lead), by, 2)], wants, [])
    == [RoleWrite(Team("a"), Some(Member), 3)]
  // A higher role of the directory still counts.
  assert follow(
      [Now(Team("a"), Some(Member), "eve", 2)],
      Wants([Held(Team("a"), Lead)]),
      [],
    )
    == [RoleWrite(Team("a"), Some(Lead), 3)]
}

pub fn who_left_loses_every_role_test() -> Nil {
  let now = [
    Now(Team("a"), Some(Member), by, 3),
    Now(Team("b"), Some(Lead), "eve", 1),
  ]
  assert follow(now, Gone, ["eve"])
    == [RoleWrite(Team("a"), None, 4), RoleWrite(Team("b"), None, 2)]
}

pub fn the_last_administrator_stays_one_test() -> Nil {
  let now = [Now(Company, Some(Lead), by, 1)]
  assert follow(now, Gone, ["ann"]) == []
  assert follow(now, Wants([]), ["ann"]) == []
  assert follow(now, Gone, ["ann", "eve"]) == [RoleWrite(Company, None, 2)]
}
