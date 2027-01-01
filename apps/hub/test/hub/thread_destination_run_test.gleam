//// The output of a scheduled run in the thread of its team.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Post}
import gleam/http/request
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/conversation_list_support as public
import hub/steering_postgres_test as inbox
import hub/support
import hub/team_board_support as board
import hub/thread_destination_support.{type Setup, Said, Uploaded} as chat
import pog
import sessions
import triggers
import wisp/simulate

const denied = Some(triggers.Failed("destination_denied"))

pub fn a_run_posts_its_answer_and_files_to_the_thread_only_test() -> Nil {
  use setup <- chat.with_setup
  let destination = chat.destination(setup, "root1")
  let #(id, prompt) = chat.fired(setup, destination)
  assert chat.delivery_of(setup, id) == Some(triggers.Pending(""))
  chat.answer(setup, prompt, "two orders are late", ["report.csv"])
  chat.deliver(setup.context)
  chat.deliver(setup.context)
  let out = chat.sent(setup)
  let to = chat.address(setup, "root1")
  let assert [Said(a, text, []), Uploaded(b, "report.csv"), Said(c, "", files)] =
    out
  assert a == to && b == to && c == to
  assert files == ["report.csv"]
  assert string.contains(text, "Morning report")
  assert string.contains(text, "two orders are late")
  assert !string.contains(chat.texts(out), "PRIVATE-DRAFT")
  assert chat.delivery_of(setup, id) == Some(triggers.Delivered)
}

pub fn a_run_started_by_hand_posts_there_too_test() -> Nil {
  use setup <- chat.with_setup
  let destination = chat.destination(setup, "root1")
  let prompt = support.fresh("by hand")
  let assert #(200, body) =
    chat.schedule(setup, prompt, chat.posting(setup, destination))
  let id = board.text(body, ["id"])
  let start =
    simulate.request(Post, "/")
    |> request.set_header("idempotency-key", support.fresh("key"))
  let assert #(202, _) =
    public.call(
      setup.context,
      setup.world.bo,
      Post,
      "triggers/{id}/runs",
      [id],
      start,
    )
  chat.run_due(setup)
  chat.answer(setup, prompt, "done by hand", [])
  chat.deliver(setup.context)
  let assert [Said(to, text, [])] = chat.sent(setup)
  assert to == chat.address(setup, "root1")
  assert string.contains(text, "done by hand")
}

pub fn a_quiet_run_with_nothing_to_report_posts_nothing_test() -> Nil {
  use setup <- chat.with_setup
  let destination = chat.destination(setup, "root1")
  let prompt = support.fresh("quiet")
  let assert #(200, body) =
    chat.schedule(setup, prompt, chat.quietly(setup, destination))
  chat.run_later(setup)
  chat.answer(setup, prompt, "NOTHING TO REPORT", [])
  chat.deliver(setup.context)
  assert chat.sent(setup) == []
  assert chat.delivery_of(setup, board.text(body, ["id"]))
    == Some(triggers.Silent)
}

/// A run that is answered, and revoked before it is delivered.
fn revoked(setup: Setup, revoke: fn(String) -> Nil) -> Nil {
  let destination = chat.destination(setup, "root1")
  let #(id, prompt) = chat.fired(setup, destination)
  chat.answer(setup, prompt, "late", ["report.csv"])
  revoke(destination)
  chat.deliver(setup.context)
  assert chat.sent(setup) == []
  assert chat.delivery_of(setup, id) == denied
}

/// What the author wrote into the run while the agent worked is not for the
/// thread, and the answer may speak of it.
pub fn a_message_that_joined_the_run_keeps_it_out_of_the_thread_test() -> Nil {
  use setup <- chat.with_setup
  let context = setup.context
  let destination = chat.destination(setup, "root1")
  let #(id, prompt) = chat.fired(setup, destination)
  let #(turn, _) = board.engine_takes(setup.world, prompt)
  let assert [session_id] = own_sessions(setup, prompt)
  let assert Ok(_) =
    context.accept_message(
      session_id,
      support.fresh("aside"),
      "only between us",
      setup.world.bo.id,
    )
  let assert [#(sequence, text)] = inbox.pending(context, turn)
  let assert #(200, _) =
    inbox.record(context, turn, "read", [inbox.correction(sequence, text)])
  let assert Ok(_) =
    sessions.complete_turn(
      context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: "{\"text\":\"about what is between us\"}",
      private_draft: "",
    )
  chat.deliver(context)
  assert chat.sent(setup) == []
  assert chat.delivery_of(setup, id)
    == Some(triggers.Failed("thread_joined_a_working_turn"))
}

fn own_sessions(setup: Setup, prompt: String) -> List(String) {
  let assert Ok(found) =
    pog.query("select session_id from sessions.message where body like $1")
    |> pog.parameter(pog.text("%" <> prompt <> "%"))
    |> pog.returning(decode.field(0, decode.string, decode.success))
    |> pog.execute(setup.context.database)
  found.rows
}

pub fn a_removed_destination_stops_queued_delivery_test() -> Nil {
  use setup <- chat.with_setup
  revoked(setup, chat.remove(setup, _))
}

pub fn an_author_who_left_the_team_is_not_delivered_for_test() -> Nil {
  use setup <- chat.with_setup
  revoked(setup, fn(_) { board.leave(setup.world, setup.world.bo.id) })
}

pub fn a_destination_removed_before_admission_queues_nothing_test() -> Nil {
  use setup <- chat.with_setup
  let destination = chat.destination(setup, "root1")
  let prompt = support.fresh("gone")
  let assert #(200, body) =
    chat.schedule(setup, prompt, chat.posting(setup, destination))
  chat.remove(setup, destination)
  chat.run_later(setup)
  assert chat.delivery_of(setup, board.text(body, ["id"])) == denied
  chat.answer(setup, prompt, "kept", [])
  chat.deliver(setup.context)
  assert chat.sent(setup) == []
}

pub fn revocation_between_two_parts_stops_the_rest_test() -> Nil {
  use setup <- chat.with_setup
  let destination = chat.destination(setup, "root1")
  let #(id, prompt) = chat.fired(setup, destination)
  chat.answer(setup, prompt, string.repeat("line of text\n", 3000), [
    "report.csv",
  ])
  let revoking =
    chat.with_chat(setup, fn(_) {
      chat.remove(setup, destination)
      Ok(Nil)
    })
  chat.deliver(revoking.context)
  let assert [Said(..)] = chat.sent(setup)
  assert chat.delivery_of(setup, id) == denied
}

pub fn revocation_between_two_files_stops_the_rest_test() -> Nil {
  use setup <- chat.with_setup
  let destination = chat.destination(setup, "root1")
  let #(id, prompt) = chat.fired(setup, destination)
  chat.answer(setup, prompt, "short", ["one.txt", "two.txt"])
  let revoking =
    chat.with_chat(setup, fn(out) {
      case out {
        Uploaded(..) -> board.leave(setup.world, setup.world.bo.id)
        Said(..) -> Nil
      }
      Ok(Nil)
    })
  chat.deliver(revoking.context)
  let out = chat.sent(setup)
  assert list.length(out) == 2
  let assert [Said(..), Uploaded(..)] = out
  assert chat.delivery_of(setup, id) == denied
}

pub fn a_restart_during_an_upload_leaves_the_files_unconfirmed_test() -> Nil {
  use setup <- chat.with_setup
  let out =
    restarted_at(setup, fn(out) {
      case out {
        Uploaded(..) -> True
        Said(..) -> False
      }
    })
  let assert [Said(_, _, []), Uploaded(_, "report.csv")] = out
  Nil
}

pub fn a_restart_during_the_files_post_posts_nothing_twice_test() -> Nil {
  use setup <- chat.with_setup
  let out =
    restarted_at(setup, fn(out) {
      case out {
        Said(files: [_, ..], ..) -> True
        Said(..) | Uploaded(..) -> False
      }
    })
  let assert [Said(_, _, []), Uploaded(_, "report.csv"), Said(_, "", _)] = out
  Nil
}

/// Delivers in a process that dies at the call `dies`, as a hub that restarts
/// there does, and then delivers again. Returns what went out before.
fn restarted_at(setup: Setup, dies: fn(chat.Out) -> Bool) -> List(chat.Out) {
  let destination = chat.destination(setup, "root1")
  let #(id, prompt) = chat.fired(setup, destination)
  chat.answer(setup, prompt, "short", ["report.csv"])
  let dying =
    chat.with_chat(setup, fn(out) {
      case dies(out) {
        True -> process.kill(process.self())
        False -> Nil
      }
      Ok(Nil)
    })
  let pid = process.spawn_unlinked(fn() { chat.deliver(dying.context) })
  let monitor = process.monitor(pid)
  let assert Ok(process.ProcessDown(reason: process.Killed, ..)) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(10_000)
  let out = chat.sent(setup)
  chat.deliver(setup.context)
  assert chat.sent(setup) == []
  assert chat.delivery_of(setup, id)
    == Some(triggers.Failed("files_unconfirmed"))
  out
}
