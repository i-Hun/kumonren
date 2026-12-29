//// The receipt binds the operation and decoded arguments of a skill write
//// so the same request can be retried without another write.

import gleam/json
import gleam/option.{None}
import gleam/result
import hub/skill_replies
import hub/skill_write.{type Write}
import identity
import mcp_calls
import pog
import storage

pub const tool = "skills"

pub fn arguments(write: Write) -> String {
  let fields = case write {
    skill_write.Create(description:, instructions:, files:, ..) -> [
      #("action", json.string("create")),
      #("description", json.string(description)),
      #("instructions", json.string(instructions)),
      #("files", json.array(files, skill_replies.file_json)),
    ]
    skill_write.Patch(old_text:, new_text:, file:, ..) -> [
      #("action", json.string("patch")),
      #("old_text", json.string(old_text)),
      #("new_text", json.string(new_text)),
      #("file", json.string(file)),
    ]
    skill_write.Undo(..) -> [#("action", json.string("undo"))]
  }
  json.object([#("name", json.string(write.name)), ..fields]) |> json.to_string
}

pub fn read(
  db: pog.Connection,
  grant: identity.Grant,
  id: String,
  arguments: String,
) -> Result(mcp_calls.Earlier, storage.Failure) {
  mcp_calls.find_call(
    db,
    turn_id: grant.turn_id,
    call_id: id,
    tool:,
    arguments:,
    plan: None,
    route: None,
  )
  |> result.map_error(failed)
}

pub fn start(
  tx: pog.Connection,
  grant: identity.Grant,
  id: String,
  arguments: String,
) -> Result(mcp_calls.Earlier, storage.Failure) {
  mcp_calls.start_call(
    tx,
    turn_id: grant.turn_id,
    call_id: id,
    tool:,
    arguments:,
    session_id: grant.session_id,
    address: None,
    limit: None,
    place: None,
    plan: None,
  )
  |> result.map_error(failed)
}

pub fn finish(
  tx: pog.Connection,
  turn: String,
  id: String,
  text: String,
) -> Result(Nil, storage.Failure) {
  mcp_calls.finish_call(tx, turn_id: turn, call_id: id, result: text)
  |> result.map_error(failed)
}

fn failed(refusal: mcp_calls.Refusal) -> storage.Failure {
  case refusal {
    mcp_calls.TryAgain -> storage.Unavailable
    mcp_calls.Broken(detail) -> storage.Defect(detail)
  }
}
