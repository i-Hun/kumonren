//// A card of a personal agent keeps its disk until it is closed.

import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/delegation_support as turns
import hub/operator
import hub/sandbox_reaper
import hub/sandbox_reaper_test
import hub/support
import hub/team_board/due
import hub/team_board/settle
import hub/team_board_support as board
import hub/turn_sandbox
import people
import session_sandboxes
import task_assignments
import task_disks
import task_personal
import tasks

const owner = "person/local"

/// A card that the person gave to their agent, with its first turn claimed.
fn started(world: board.World) -> #(String, support.Turn, String) {
  let chat = support.claimed(world.context, support.fresh("origin"))
  let title = support.fresh("clone")
  let assert #(200, made) =
    support.call(world.context, chat, chat.token, "tasks", "create", [
      #("action", json.string("add")),
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
    ])
  board.complete(world, chat, "Created")
  due.pass(world.context)
  let #(turn, claim) = turns.take(world.context, title)
  #(board.text(made, ["task", "id"]), turn, claim)
}

fn reap(world: board.World) -> List(String) {
  let asked: Subject(String) = process.new_subject()
  let assert Ok(Nil) =
    sandbox_reaper.pass(
      world.database,
      sandbox_reaper_test.removal(fn(name) {
        process.send(asked, name)
        Ok(Nil)
      }),
    )
  removed(asked)
}

fn removed(asked: Subject(String)) -> List(String) {
  case process.receive(asked, 0) {
    Ok(name) -> [name, ..removed(asked)]
    Error(Nil) -> []
  }
}

/// The sandbox of the next message in the conversation of the card.
fn talk(world: board.World, session: String) -> #(support.Turn, String) {
  let marker = support.fresh("more")
  let assert Ok(_) =
    world.context.accept_message(session, marker, marker, people.local_user.id)
  turns.take(world.context, marker)
}

/// The conversation of the first attempt of the card.
fn conversation(world: board.World, id: String) -> String {
  let assert Ok(task_personal.Bound(session, _)) =
    task_personal.opening(world.database, owner, id, 1)
  session
}

pub fn a_card_keeps_one_disk_across_its_turns_until_it_is_closed_test() -> Nil {
  use world <- board.with_world
  assert owner == "person/" <> people.local_user.id
  let #(id, turn, claim) = started(world)
  let disk = turn_sandbox.of_card(owner, id)
  assert turns.sandbox_name(claim) == disk
  assert string.starts_with(disk, "c-")
  assert board.text(claim, ["sandbox", "home"]) == "card"
  let session = conversation(world, id)
  board.complete(world, turn, "Cloned")
  settle.pass(world.context)
  assert !list.contains(reap(world), disk)
  // A later message of the person finds the files that the run left.
  let #(later, claim) = talk(world, session)
  assert turns.sandbox_name(claim) == disk
  // The card is closed while this turn still works on the disk.
  assert tasks.cancel(world.context.tasks, owner, id) == Ok(tasks.Applied)
  assert !list.contains(reap(world), disk)
  board.complete(world, later, "Done")
  assert list.contains(reap(world), disk)
  assert !list.contains(reap(world), disk)
  // The disk is gone: a later message gets a sandbox of one turn.
  let #(last, claim) = talk(world, session)
  assert turns.sandbox_name(claim) == session_sandboxes.turn_name(last.id)
  board.complete(world, last, "Answered")
}

pub fn a_disk_that_was_not_removed_is_asked_for_again_test() -> Nil {
  use world <- board.with_world
  let #(id, turn, _) = started(world)
  let disk = turn_sandbox.of_card(owner, id)
  assert tasks.cancel(world.context.tasks, owner, id) == Ok(tasks.Applied)
  board.complete(world, turn, "Stopped")
  let assert Ok(Nil) =
    sandbox_reaper.pass(
      world.database,
      sandbox_reaper_test.removal(fn(_) {
        Error(sandbox_reaper.OtherStatus(503))
      }),
    )
  assert list.contains(reap(world), disk)
}

pub fn a_key_opens_only_a_card_disk_of_its_own_person_test() -> Nil {
  use world <- board.with_world
  let #(id, turn, _) = started(world)
  let disk = turn_sandbox.of_card(owner, id)
  assert task_disks.on_board(world.database, owner, disk) == Ok(True)
  assert task_disks.on_board(world.database, "person/other", disk) == Ok(False)
  assert task_disks.card(world.database, owner, disk) == Ok(Some(id))
  // The conversation still names the disk, but no card of the person has it.
  let session = conversation(world, id)
  board.complete(world, turn, "Cloned")
  let assert Ok(Nil) = task_disks.forget(world.database, disk)
  let marker = support.fresh("forged")
  let assert Ok(_) =
    world.context.accept_message(session, marker, marker, people.local_user.id)
  assert support.claim(world.context, support.fresh("claim")).0 == 204
}

/// Also when no conversation names it any more.
pub fn a_backup_lists_the_disk_of_a_card_by_its_card_test() -> Nil {
  use world <- board.with_world
  let id = support.fresh("kept")
  let assert Ok(_) =
    tasks.create(
      world.context.tasks,
      board_id: owner,
      task_id: id,
      title: id,
      body: id,
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
  let disk = turn_sandbox.of_card(owner, id)
  let assert Ok(Nil) =
    task_disks.keep(world.database, task_disks.Disk(disk, owner, id))
  let assert Ok(listed) = operator.run(world.database, operator.Sandboxes)
  assert string.contains(listed, disk)
  let assert Ok(Nil) = task_disks.forget(world.database, disk)
  Nil
}
