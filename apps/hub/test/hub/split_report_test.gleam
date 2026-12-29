//// A waiting result is one event, including its call id, even after reclaim.

import delegation
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/delegation_support
import hub/history_wire
import hub/send_support
import hub/split_parts
import hub/support
import sessions

pub fn large_waiting_report_survives_journal_and_reclaim_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(session, turn) = send_support.claimed(context)
  let id = string.repeat("\u{10400}", 64)
  let parts = list.index_map(list.repeat(Nil, 26), fn(_, i) { part(i) })
  let split =
    delegation.Split(
      turn.id,
      id,
      False,
      session,
      "local",
      "team",
      "digest",
      "",
      None,
      "2030-01-01T00:00:00Z",
      False,
      True,
      0,
      parts,
    )
  let work =
    list.map(parts, fn(p) {
      delegation.Work(p.title, p.instructions, p.agent, "")
    })
  let call =
    history.ToolCall(id, "split_task", delegation_support.arguments(work, 60))
  let text = string.repeat("\u{10400}", 10_000)
  let answer = json.object([#("text", json.string(text))]) |> json.to_string
  let done = sessions.Done(answer, "private")
  let found =
    list.map(parts, fn(part) {
      let turn = sessions.Turn(part.task_id, done)
      split_parts.Found(part, Some(turn), True, False)
    })
  let report = split_parts.report(split, found)
  let events = [
    history.Recorded(1, history.Said(history.ModelReply("", "", [call]))),
    history.Recorded(2, history.CallStarted(id)),
    history.Recorded(3, history.Said(history.ToolResult(id, report, None))),
  ]
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", "split", [
      #("events", history_wire.journal(events)),
    ])
  let assert Ok(Nil) = sessions.release_claim(database, turn.id, 1)
  let next = send_support.resume(context, session)
  assert next.id == turn.id
  let assert #(200, body) =
    support.call(context, next, next.token, "history", "read", [])
  let decoder =
    decode.at(["entries"], decode.list(history_wire.event_decoder()))
  let assert Ok([_, _, history.Said(history.ToolResult(saved_id, saved, None))]) =
    json.parse(body, decoder)
  assert saved_id == id
  assert saved == report
  assert string.contains(saved, "(cut here)")
  list.each(parts, fn(part) {
    assert string.contains(saved, part.title <> "\nOutcome: done\n\n\u{10400}")
  })
}

fn part(position: Int) -> delegation.Part {
  let n = int.to_string(position + 1)
  delegation.Part(
    position,
    "task-" <> n,
    "session-" <> n,
    "Work " <> n,
    "Do it",
    "",
  )
}
