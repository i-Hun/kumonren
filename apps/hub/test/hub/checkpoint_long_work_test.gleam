//// The checkpoints of long work: several in a turn, tries that saved nothing, and
//// those on the disk of a card.

import agent_checkpoints
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/checkpoint_test.{type Box} as checkpoints
import hub/support
import hub/turn_sandbox
import people
import task_assignments
import task_disks
import tasks

/// The conversation of a card, whose turn runs on a disk of its own and has a
/// checkpoint.
fn of_card(box: Box, question: String) -> #(String, String, String) {
  let session = support.fresh("s")
  let id = support.fresh("card")
  let board = "person/" <> people.local_user.id
  let disk = turn_sandbox.of_card(board, id)
  let assert Ok(_) =
    tasks.create(
      box.context.tasks,
      board_id: board,
      task_id: id,
      title: id,
      body: id,
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
  let assert Ok(Nil) =
    task_disks.keep(box.context.database, task_disks.Disk(disk, board, id))
  let there = support.in_sandbox(box.context, disk)
  let assert #(202, _) = support.message(there, session, question)
  let #(_, claimed) = support.claim_until(box.context, question, 1000)
  assert string.contains(claimed, "\"home\":\"card\"")
  let turn = support.text_of(claimed, "turn_id")
  assert checkpoints.sh(box.card, agent_checkpoints.take(turn)).0 == 0
  #(session, turn, id)
}

/// As after eleven minutes of work.
const eleven = "touch -d '11 minutes ago' .kumonren-checkpoints/tried\n"

pub fn a_long_turn_has_several_checkpoints_test() -> Nil {
  use box <- checkpoints.with_box("running")
  let #(session, turn) =
    checkpoints.conversation(box, "Long " <> support.fresh("a"))
  let take = eleven <> agent_checkpoints.take(turn)
  assert checkpoints.sh(box.home, "printf good > a\n" <> take).0 == 0
  assert checkpoints.sh(box.home, "printf bad > a").0 == 0
  let assert #(200, body) =
    checkpoints.get(box.context, checkpoints.path(session, ""))
  let ids = list.map(checkpoints.listed(body), fn(saved) { saved.0 })
  let assert [later] = list.filter(ids, fn(id) { id != turn })
  let assert [_, _] = ids
  let turns = decode.at(["turn_id"], decode.string) |> decode.list
  assert json.parse(body, decode.at(["checkpoints"], turns)) == Ok([turn, turn])
  assert checkpoints.get(box.context, checkpoints.path(session, "/" <> later)).0
    == 200
  assert checkpoints.restore(box.context, session, later).0 == 200
  assert checkpoints.sh(box.home, "cat a") == #(0, "good")
}

pub fn a_conversation_tells_when_nothing_was_saved_test() -> Nil {
  use box <- checkpoints.with_box("running")
  let #(session, turn) =
    checkpoints.conversation(box, "Large " <> support.fresh("a"))
  let fill = "for i in $(seq 70); do truncate -s 8000k f$i; done\n"
  let take = eleven <> agent_checkpoints.take(turn)
  assert checkpoints.sh(box.home, fill <> take).0 == agent_checkpoints.too_large
  let missed = {
    use turn <- decode.field("turn_id", decode.string)
    use message <- decode.field("message", decode.string)
    use too_large <- decode.field("too_large", decode.bool)
    decode.success(#(turn, string.slice(message, 0, 6), too_large))
  }
  let missed = decode.at(["missed"], decode.list(missed))
  let assert #(200, body) =
    checkpoints.get(box.context, checkpoints.path(session, ""))
  assert json.parse(body, missed) == Ok([#(turn, "Large ", True)])
  // It is not a matter of another conversation.
  let other = support.fresh("s")
  checkpoints.ended(
    box,
    checkpoints.running(box.context, other, "Other " <> turn),
  )
  let assert #(200, body) =
    checkpoints.get(box.context, checkpoints.path(other, ""))
  assert json.parse(body, missed) == Ok([])
}

pub fn the_files_of_a_card_are_restored_on_its_own_disk_test() -> Nil {
  use box <- checkpoints.with_box("running")
  let context = box.context
  assert checkpoints.sh(box.card, "printf one > a").0 == 0
  assert checkpoints.sh(box.home, "printf mine > a").0 == 0
  let #(session, turn, id) = of_card(box, "Card " <> support.fresh("a"))
  assert checkpoints.sh(box.card, "printf two > a").0 == 0
  let assert #(200, body) =
    checkpoints.get(context, checkpoints.path(session, ""))
  let assert [#(saved, _, False)] = checkpoints.listed(body)
  assert saved == turn
  let task = decode.at(["task_id"], decode.optional(decode.string))
  assert json.parse(body, task) == Ok(Some(id))

  // The card still works there.
  let assert #(409, body) = checkpoints.restore(context, session, turn)
  assert support.text_of(body, "error") == "turn_running"
  checkpoints.ended(box, turn)
  // Work on the disk of the person does not hold it back.
  let other = support.fresh("s")
  let busy = checkpoints.running(context, other, "Busy " <> turn)
  assert checkpoints.get(context, checkpoints.path(session, "/" <> turn)).0
    == 200
  assert checkpoints.restore(context, session, turn).0 == 200
  assert checkpoints.sh(box.card, "cat a") == #(0, "one")
  assert checkpoints.sh(box.home, "cat a") == #(0, "mine")
  checkpoints.ended(box, busy)
  let assert #(200, body) =
    checkpoints.get(context, checkpoints.path(other, ""))
  assert json.parse(body, task) == Ok(None)

  let disk = turn_sandbox.of_card("person/" <> people.local_user.id, id)
  let assert Ok(Nil) = task_disks.forget(context.database, disk)
  Nil
}
