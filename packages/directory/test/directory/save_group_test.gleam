import directory/domain
import directory/fake
import directory/save_group/handler
import gleam/erlang/process
import gleam/option.{type Option, None, Some}

fn save(
  groups: List(domain.Group),
  change: handler.Change,
  members: List(String),
) -> #(Result(domain.Group, handler.Refusal), Option(fake.Wrote)) {
  let wrote = process.new_subject()
  let store = fake.store([fake.ann()], groups, None, wrote)
  let group = domain.NewGroup("Engineering", None, members)
  let answer = handler.handle(store, handler.Command(change, group))
  #(answer, option.from_result(process.receive(wrote, 0)))
}

pub fn a_member_named_twice_is_a_member_once_test() -> Nil {
  let assert #(Ok(group), Some(fake.WroteGroup(written))) =
    save([], handler.Create("g1"), ["u1", "u1"])
  assert group == written
  assert group.members == ["u1"]
}

/// A group that comes before its member writes nothing.
pub fn a_member_has_to_be_known_test() -> Nil {
  assert save([], handler.Create("g1"), ["u1", "u2"])
    == #(Error(handler.Refused(domain.Invalid("members"))), None)
}

pub fn a_name_belongs_to_one_group_test() -> Nil {
  let there = domain.Group("g1", "Engineering", None, [])
  assert save([there], handler.Create("g2"), [])
    == #(Error(handler.Refused(domain.Taken("displayName"))), None)
  let assert #(Ok(_), Some(_)) = save([there], handler.Replace("g1"), [])
  Nil
}

pub fn only_a_group_that_is_there_is_replaced_test() -> Nil {
  assert save([], handler.Replace("g9"), [])
    == #(Error(handler.Refused(domain.NotFound)), None)
}
