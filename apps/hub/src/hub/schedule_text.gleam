//// What the tool `schedule` says about a trigger, and the id of a new one.

import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/send_record
import triggers

const finished_listed = 10

/// The same turn and call give the same id, on any hub.
pub fn id(turn_id: String, call_id: String) -> String {
  let key = send_record.request_id(turn_id, call_id)
  let digest = crypto.hash(crypto.Sha256, <<key:utf8>>)
  string.lowercase(bit_array.base16_encode(digest)) |> string.slice(0, 32)
}

fn narrowed(plan: triggers.Plan) -> String {
  case triggers.narrowed_to(plan) {
    Some(#(field, values)) ->
      " whose " <> field <> " is " <> string.join(values, " or ")
    None -> ""
  }
}

/// What can start and the newest of the finished ones, each list as it came:
/// the model pays for every prompt here.
pub fn lines(all: List(triggers.Trigger)) -> String {
  let at = timestamp.to_rfc3339(timestamp.system_time(), calendar.utc_offset)
  let #(finished, live) = list.partition(all, triggers.finished)
  let older = case list.length(finished) - finished_listed {
    count if count > 0 -> [
      int.to_string(count) <> " older finished schedules are not listed here.",
    ]
    _ -> []
  }
  let listed = list.append(live, list.take(finished, finished_listed))
  ["It is now " <> at <> ".", ..list.map(listed, line)]
  |> list.append(older)
  |> string.join("\n")
}

/// One trigger of a person, in one or two lines.
pub fn line(trigger: triggers.Trigger) -> String {
  let starts = case trigger.loop_status {
    Some(status) -> "loop " <> status
    None ->
      case
        triggers.expression(trigger.plan),
        triggers.checked_by(trigger.plan)
      {
        Some(#(cron, zone)), _ -> "cron \"" <> cron <> "\" in " <> zone
        None, Some(_) -> "on an event" <> narrowed(trigger.plan)
        None, None -> "once"
      }
  }
  let over = triggers.finished(trigger)
  let next = case trigger.next_at {
    // The status of a loop says why it ended.
    _ if over && trigger.loop_status != None -> ""
    _ if over -> ", finished"
    _ if trigger.paused -> ", paused"
    Some(at) ->
      ", next "
      <> timestamp.to_rfc3339(
        timestamp.from_unix_seconds(at),
        calendar.utc_offset,
      )
    None -> ""
  }
  let script = case trigger.script {
    Some(script) -> "\n  script: " <> script
    None -> ""
  }
  let report = case trigger.report == triggers.kept {
    True -> ""
    False -> "\n  report: " <> triggers.report_name(trigger.report)
  }
  trigger.id
  <> " \""
  <> trigger.name
  <> "\": "
  <> starts
  <> next
  <> "\n  prompt: "
  <> trigger.prompt
  <> script
  <> report
}
