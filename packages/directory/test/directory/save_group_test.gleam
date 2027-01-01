import directory/domain.{Difference, NewGroup}
import gleam/option.{None}

pub fn a_member_named_twice_is_a_member_once_test() -> Nil {
  let new = NewGroup("Engineering", None, ["u1", "u2", "u1"])
  assert domain.checked_group(new) == Ok(NewGroup(..new, members: ["u1", "u2"]))
}

pub fn who_came_and_who_went_test() -> Nil {
  assert domain.difference(["u1", "u2", "u3"], ["u4", "u3", "u1", "u5"])
    == Difference(joined: ["u4", "u5"], left: ["u2"])
  assert domain.difference([], []) == Difference(joined: [], left: [])
}
