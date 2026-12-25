import delegation
import gleam/list
import gleam/string

fn part(title: String, instructions: String) -> delegation.Work {
  delegation.Work(title:, instructions:, agent: "")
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

pub fn two_to_four_parts_are_allowed_test() -> Nil {
  let one = part("Only", "All of it.")
  assert delegation.check(two(), 30) == Ok(Nil)
  assert delegation.check(list.repeat(one, 4), 30) == Ok(Nil)
  assert refused([one], 30)
  assert refused([], 30)
  assert refused(list.repeat(one, 5), 30)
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
  assert delegation.digest(two(), 30) == digest
  assert delegation.digest(two(), 31) != digest
  assert delegation.digest(list.reverse(two()), 30) != digest
  // What stands in one field never passes for two fields.
  assert delegation.digest([part("a\",\"b", "c"), part("d", "e")], 30)
    != delegation.digest([part("a", "b\",\"c"), part("d", "e")], 30)
}

pub fn a_task_id_depends_on_turn_and_position_test() -> Nil {
  let id = delegation.task_id("turn", 0)
  assert string.starts_with(id, "part-")
  assert delegation.task_id("turn", 0) == id
  assert delegation.task_id("turn", 1) != id
  assert delegation.task_id("other", 0) != id
}
