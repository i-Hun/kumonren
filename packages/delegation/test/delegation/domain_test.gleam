import delegation
import gleam/list
import gleam/string

fn part(title: String, instructions: String) -> delegation.Work {
  delegation.Work(title:, instructions:, agent: "", role: "")
}

fn two() -> List(delegation.Work) {
  [part("First", "Do the first."), part("Second", "Do the second.")]
}

fn refused(parts: List(delegation.Work), wait_minutes: Int) -> Bool {
  case delegation.check(parts, wait_minutes) {
    Error(delegation.Invalid(_)) -> True
    Error(delegation.OtherSplit) | Error(delegation.NotStored(_)) | Ok(Nil) ->
      False
  }
}

pub fn a_split_needs_at_least_one_part_test() -> Nil {
  let one = part("Only", "All of it.")
  assert refused([], 30)
  assert delegation.check([one], 30) == Ok(Nil)
  assert delegation.check(two(), 30) == Ok(Nil)
}

pub fn a_split_has_at_most_fifty_parts_test() -> Nil {
  let one = part("Only", "All of it.")
  assert delegation.check(list.repeat(one, 50), 30) == Ok(Nil)
  assert delegation.check(list.repeat(one, 51), 30)
    == Error(delegation.Invalid("there must be at most 50 parts"))
}

pub fn a_part_needs_a_title_and_instructions_test() -> Nil {
  let good = part("Good", "Do.")
  assert refused([good, part(" \n", "Do.")], 30)
  assert refused([good, part("Title", "  ")], 30)
  assert refused([good, part(string.repeat("t", 201), "Do.")], 30)
  assert refused([good, part("Title", string.repeat("i", 20_001))], 30)
  assert refused([good, part("Title", "a\u{0000}b")], 30)
  assert delegation.check(
      [good, part(string.repeat("t", 200), string.repeat("i", 20_000))],
      30,
    )
    == Ok(Nil)
}

pub fn the_wait_is_one_minute_to_one_day_test() -> Nil {
  assert refused(two(), 0)
  assert refused(two(), 1441)
  assert delegation.check(two(), 1) == Ok(Nil)
  assert delegation.check(two(), 1440) == Ok(Nil)
}

pub fn a_digest_tells_other_work_apart_test() -> Nil {
  let digest = delegation.digest(two(), 30)
  // A held call must still match the digest saved before call ids were kept.
  assert digest
    == "aaa960cd33bd606b32fbe777988d434f4e35a16cb918b102680df874a54ab232"
  assert delegation.digest(two(), 31) != digest
  assert delegation.digest(list.reverse(two()), 30) != digest
  // What stands in one field never passes for two fields.
  assert delegation.digest([part("a\",\"b", "c"), part("d", "e")], 30)
    != delegation.digest([part("a", "b\",\"c"), part("d", "e")], 30)
}

pub fn a_role_is_bound_to_its_part_without_changing_old_digests_test() -> Nil {
  let assert [first, second] = two()
  assert delegation.digest(two(), 30)
    == "aaa960cd33bd606b32fbe777988d434f4e35a16cb918b102680df874a54ab232"
  let reviewer = delegation.Work(..first, role: "Reviewer")
  let digest = delegation.digest([reviewer, second], 30)
  assert digest != delegation.digest(two(), 30)
  assert digest
    != delegation.digest([delegation.Work(..first, role: "Tester"), second], 30)
  assert digest
    != delegation.digest(
      [first, delegation.Work(..second, role: "Reviewer")],
      30,
    )
  assert refused([delegation.Work(..first, role: "a\u{0000}b"), second], 30)
  assert refused([delegation.Work(..reviewer, instructions: ""), second], 30)
}

pub fn a_task_id_depends_on_turn_call_and_position_test() -> Nil {
  let id = delegation.task_id("turn", "call", 0)
  assert string.starts_with(id, "part-")
  assert delegation.task_id("turn", "call", 0) == id
  assert delegation.task_id("turn", "call", 1) != id
  assert delegation.task_id("other", "call", 0) != id
  assert delegation.task_id("turn", "other", 0) != id
  assert delegation.task_id("turn:a", "b", 1)
    != delegation.task_id("turn", "a:b", 1)
  assert delegation.task_id("turn", "call1", 2)
    != delegation.task_id("turn", "call", 12)
}
