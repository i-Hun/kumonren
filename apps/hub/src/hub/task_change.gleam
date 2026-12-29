//// The engine can reconcile a pinned change but cannot supply the operation.
//// Only the interactive worker, or the own attempt of a card with a standing
//// change, may record an imminent dispatch.

import api_keys
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/change_approval
import hub/change_completion
import hub/change_dispatch
import hub/change_readback
import hub/context.{type Context}
import hub/key_session
import hub/mcp/bindings
import hub/mcp/caller
import hub/mcp/free_call
import hub/reply
import hub/split_guard
import hub/tasks_api
import hub/turn_access
import identity
import session_activity
import storage
import task_changes.{type Binding}
import wisp.{type Request, type Response}

type RequestBody {
  Read
  /// The calls that read the two heads of a standing change.
  Complete(task: String, base_call: String, head_call: String)
  Save(
    task: String,
    version: Int,
    state: String,
    proof: Option(Proof),
    start: Bool,
  )
}

type Proof {
  Proof(plan: String, lines: String)
}

fn decoder() -> decode.Decoder(RequestBody) {
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  let size = dict.size(fields)
  case size {
    0 -> decode.success(Read)
    3 | 4 | 5 -> {
      use <- bool.lazy_guard(dict.has_key(fields, "base_call"), fn() {
        use task <- decode.field("task", decode.string)
        use base <- decode.field("base_call", decode.string)
        use head <- decode.field("head_call", decode.string)
        decode.success(Complete(task, base, head))
      })
      use task <- decode.field("task", decode.string)
      use version <- decode.field("version", decode.int)
      use state <- decode.field("state", decode.string)
      case size {
        3 -> decode.success(Save(task, version, state, None, False))
        4 -> {
          use start <- decode.field("start", decode.bool)
          decode.success(Save(task, version, state, None, start))
        }
        _ -> {
          use plan <- decode.field("plan", decode.string)
          use lines <- decode.field("lines", decode.string)
          decode.success(Save(
            task,
            version,
            state,
            Some(Proof(plan, lines)),
            False,
          ))
        }
      }
    }
    _ -> decode.failure(Read, "a task change")
  }
}

pub fn call(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_turn(request, context, turn_id)
  let denied = fn() {
    turn_access.tool_refused(context, grant)
    reply.problem("tool_denied", 403)
  }
  use <- bool.lazy_guard(
    grant.written_agent != None
      || !list.contains(grant.tools, caller.call_tools)
      || !list.contains(grant.tools, caller.call_tool),
    denied,
  )
  use right <- turn_access.require_claim(context, grant)
  use <- bool.lazy_guard(right.team != None, denied)
  use <- personal(context, grant, denied)
  case context.mcp, decode.run(body, decoder()) {
    None, _ -> denied()
    _, Error(_) -> reply.problem("invalid_body", 422)
    Some(mcp), Ok(action) -> {
      let board = tasks_api.board_of(right.person)
      let db = context.database
      // A card's own attempt sees its standing change; anyone else only what
      // an operator pinned.
      let bound = fn() {
        case change_dispatch.attempt(db, grant, right.person) {
          Ok(Some(change)) -> Ok(change)
          Ok(None) -> task_changes.current(db, board)
          Error(failure) -> Error(failure)
        }
      }
      let route = fn(tool) {
        case caller.of_grant(context, grant) {
          Ok(who) -> bindings.route(who, mcp, tool)
          Error(why) -> Error(why)
        }
      }
      case action {
        Read -> {
          use change <- found(bound())
          use owner <- ownership(context, grant, right.person, change)
          respond(change, owner, "")
        }
        Complete(task, base_call, head_call) -> {
          use change <- found(bound())
          use <- bool.lazy_guard(change.task != task, fn() {
            reply.problem("change_conflict", 409)
          })
          use owner <- ownership(context, grant, right.person, change)
          use <- bool.lazy_guard(!owner, denied)
          case change.standing, change.operation {
            Some(standing), "" -> {
              let calls = #(base_call, head_call)
              let turn = grant.turn_id
              case
                change_completion.operation(
                  db,
                  turn,
                  task,
                  standing,
                  calls,
                  route,
                )
              {
                Ok(operation) -> {
                  use saved <- found(task_changes.complete(
                    db,
                    board,
                    task,
                    operation,
                  ))
                  respond(saved, owner, "")
                }
                Error(error) -> unread(error, denied)
              }
            }
            _, _ -> denied()
          }
        }
        Save(task, version, state, proof, start) -> {
          use change <- found(bound())
          // A new task claim advances the version, fencing this worker's CAS.
          use <- bool.lazy_guard(
            change.task != task || change.version != version,
            fn() { reply.problem("change_conflict", 409) },
          )
          use owner <- ownership(context, grant, right.person, change)
          let store = fn(next, prefix) {
            use saved <- found(task_changes.save(db, board, task, version, next))
            respond(saved, owner, prefix)
          }
          case proof {
            Some(proof) -> {
              use <- bool.lazy_guard(
                !owner || change.state != "" || state != change_dispatch.pending,
                denied,
              )
              let Proof(plan, lines) = proof
              use <- change_approval.require(
                context,
                grant,
                mcp,
                change,
                plan,
                lines,
                denied,
              )
              store(change_dispatch.intent(turn_id, version + 1), "")
            }
            None -> {
              case
                change_readback.verify(db, change, turn_id, start, state, route)
              {
                Ok(#(next, prefix)) -> store(next, prefix)
                Error(error) -> unread(error, denied)
              }
            }
          }
        }
      }
    }
  }
}

fn unread(
  error: change_readback.Failure,
  denied: fn() -> Response,
) -> Response {
  case error {
    change_readback.Denied -> denied()
    change_readback.Unread(refusal) -> free_call.refused(refusal)
    change_readback.Broken -> reply.defect("invalid change observation")
  }
}

fn personal(
  context: Context,
  grant: identity.Grant,
  denied: fn() -> Response,
  next: fn() -> Response,
) -> Response {
  case split_guard.part_of(context, grant.session_id, grant.turn_id) {
    Error(split_guard.Unread) -> reply.problem("try_again", 503)
    Ok(Some(_)) -> denied()
    Ok(None) ->
      case api_keys.payer(context.database, session_id: grant.session_id) {
        Error(trouble) -> {
          key_session.log(trouble)
          reply.problem("try_again", 503)
        }
        Ok(Some(_)) -> denied()
        Ok(None) -> next()
      }
  }
}

fn found(
  result: Result(Binding, task_changes.Failure),
  next: fn(Binding) -> Response,
) -> Response {
  case result {
    Ok(change) -> next(change)
    Error(task_changes.Conflict) -> reply.problem("change_conflict", 409)
    Error(task_changes.Unavailable) -> reply.problem("try_again", 503)
    Error(task_changes.Broken) -> reply.defect("task change not stored")
  }
}

fn ownership(
  context: Context,
  grant: identity.Grant,
  person: String,
  change: Binding,
  next: fn(Bool) -> Response,
) -> Response {
  let allowed = case change.standing {
    // `change` was found through this turn's own receipt.
    Some(_) -> change_dispatch.holds(context.database, change, grant, person)
    // A trigger can also arrive as a correction after the original claim.
    None ->
      case change_dispatch.owns(change, grant) {
        False -> Ok(False)
        True -> session_activity.interactive(context.database, grant.turn_id)
      }
  }
  case allowed {
    Ok(interactive) -> next(interactive)
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect(detail)
  }
}

fn respond(change: Binding, owner: Bool, prefix: String) -> Response {
  case change_readback.visible(change.state) {
    Error(_) -> reply.defect("invalid change observation")
    Ok(state) ->
      reply.ok(
        [
          #("reads", json.array(change_completion.reads(change), json.string)),
          #("task", json.string(change.task)),
          #("operation", json.string(change.operation)),
          #("version", json.int(change.version)),
          #("state", json.string(state)),
          #("owner", json.bool(owner)),
          #("observation", json.string(prefix)),
        ],
        200,
      )
  }
}
