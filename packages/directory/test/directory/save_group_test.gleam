import directory/domain.{NewGroup}
import gleam/option.{None}

pub fn a_member_named_twice_is_a_member_once_test() -> Nil {
  let new = NewGroup("Engineering", None, ["u1", "u2", "u1"])
  assert domain.checked_group(new) == Ok(NewGroup(..new, members: ["u1", "u2"]))
}
