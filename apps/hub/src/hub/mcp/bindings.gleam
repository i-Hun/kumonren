//// A receipt binds a tool to its original destination and kind of key. Before
//// reading a plan value, and again at dispatch, check the whole persisted list:
//// an earlier answer can itself contain values from still earlier calls.

import approval_rules
import approvals
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/approval_target as target
import hub/autonomy
import hub/call_review
import hub/context.{type Context, type McpTools}
import hub/group_review
import hub/held_call.{type Call, Allowed, Call}
import hub/mcp/caller.{type Caller}
import hub/mcp/person_key
import hub/reply
import hub/send_record
import hub/send_reply
import mcp_calls
import mcp_hub
import mcp_plans
import pog
import wisp.{type Response}

pub type Plan {
  Plan(id: String, route: String, approved: Bool)
}

type Failure {
  Missing(reference: String)
  Disconnected(server: String)
  Changed
  Unavailable
}

pub fn place(id: String) -> Option(#(String, Int)) {
  case string.split(id, "/") |> list.reverse {
    [number, first, ..rest] -> {
      use number <- option.map(int.parse(number) |> option.from_result)
      #(list.reverse([first, ..rest]) |> string.join("/"), number)
    }
    _ -> None
  }
}

fn canonical(id: String) -> String {
  case place(id) {
    None -> id
    Some(#(name, number)) -> name <> "/" <> int.to_string(number)
  }
}

/// Connection metadata only: looking up a receipt must never fetch a secret.
fn resolve(
  who: Caller,
  catalog: mcp_hub.Catalog,
  keys: mcp_hub.Keys,
  reference: String,
) -> Result(mcp_hub.Tool, Failure) {
  use tool <- result.try(
    mcp_hub.describe_tool(catalog, who.scopes, reference)
    |> result.map_error(fn(why) {
      case why == mcp_hub.NoSuchTool {
        True -> Missing(reference)
        False -> Unavailable
      }
    }),
  )
  use connected <- result.try(
    mcp_hub.connected(keys, tool, who.person)
    |> result.replace_error(Unavailable),
  )
  use <- bool.guard(!connected, Error(Disconnected(tool.server)))
  Ok(tool)
}

/// A task observation is also a consumer of the saved answer.
pub fn route(
  who: Caller,
  mcp: McpTools,
  reference: String,
) -> Result(String, mcp_hub.CallerRefusal) {
  case resolve(who, caller.catalog(who, mcp.catalog), mcp.keys, reference) {
    Ok(tool) -> Ok(target.fingerprint(tool.place))
    Error(Unavailable) -> Error(mcp_hub.Undecided)
    Error(Missing(_)) | Error(Disconnected(_)) | Error(Changed) ->
      Error(mcp_hub.TurnOver)
  }
}

fn plan(
  context: Context,
  turn: String,
  id: String,
  tool: String,
  resolve: fn(String) -> Result(mcp_hub.Tool, Failure),
) -> Result(Option(Plan), Failure) {
  use <- bool.guard(!string.contains(id, "/"), Ok(None))
  use receipt <- result.try(
    mcp_plans.step_receipt(context.database, turn, id)
    |> result.replace_error(Unavailable),
  )
  case receipt {
    None -> Ok(None)
    Some(#(name, text)) -> {
      use #(numbers, routes) <- result.try(
        group_review.confirmation(text) |> result.replace_error(Changed),
      )
      use routes <- result.try(
        target.read_routes(routes) |> result.replace_error(Changed),
      )
      use route <- result.try(
        dict.get(routes, tool) |> result.replace_error(Changed),
      )
      use _ <- result.try(
        list.try_each(dict.to_list(routes), fn(pair) {
          use current <- result.try(resolve(pair.0))
          use <- bool.guard(
            target.fingerprint(current.place) != pair.1,
            Error(Changed),
          )
          Ok(Nil)
        }),
      )
      Ok(Some(Plan(send_record.request_id(turn, name), route, numbers != "")))
    }
  }
}

pub type Decision {
  Denied
  Permitted(owner: Option(String))
}

/// The gateway sees the actual send id, including the look number if any.
pub fn permitted(
  context: Context,
  call: Call,
  who: Caller,
  catalog: mcp_hub.Catalog,
  keys: mcp_hub.Keys,
  mode: mcp_hub.Mode,
  place: String,
) -> Result(Decision, mcp_hub.CallerRefusal) {
  let resolve = resolve(who, catalog, keys, _)
  let checked = {
    use original <- result.try(plan(
      context,
      call.grant.turn_id,
      call.id,
      call.tool,
      resolve,
    ))
    use current <- result.map(resolve(call.tool))
    let same = case original {
      None -> True
      Some(plan) -> plan.route == target.fingerprint(place)
    }
    case same && current.place == place && current.mode == mode {
      True -> Permitted(option.map(original, fn(plan) { plan.id }))
      False -> Denied
    }
  }
  case checked {
    Ok(allowed) -> Ok(allowed)
    Error(Unavailable) -> Error(mcp_hub.Undecided)
    Error(Changed) | Error(Disconnected(_)) | Error(Missing(_)) -> Ok(Denied)
  }
}

/// The caller holds the turn claim. Compare the route and the persisted plan
/// against the catalog that stays locked through receipt reservation.
pub fn lock_route(
  context: Context,
  tx: pog.Connection,
  call: Call,
  who: Caller,
  keys: mcp_hub.Keys,
  mode: mcp_hub.Mode,
  place: String,
  plan: Option(String),
) -> Result(Nil, approvals.Refusal) {
  use _ <- result.try(
    approval_rules.hold(tx) |> result.map_error(call_review.refusal),
  )
  use _ <- result.try(
    mcp_hub.hold_catalog(tx) |> result.map_error(call_review.refusal),
  )
  let locked = context.Context(..context, database: tx)
  let catalog = caller.catalog(who, autonomy.catalog(tx, context.autonomy))
  let keys = mcp_hub.connections_in_transaction(keys, tx)
  use current <- result.try(
    permitted(locked, call, who, catalog, keys, mode, place)
    |> result.replace_error(approvals.TryAgain),
  )
  case current {
    Permitted(owner) if owner == plan -> Ok(Nil)
    Permitted(_) | Denied -> Error(approvals.Denied)
  }
}

/// Refuse a matching, unused approval durably. Never replay the result of a
/// concurrent send on a failed authorization check, or spend an unrelated yes.
pub fn deny(
  context: Context,
  who: Caller,
  call: Call,
  text: String,
) -> Result(Nil, approvals.Refusal) {
  use <- bool.lazy_guard(call.tool == caller.call_tools, fn() {
    cancel_list(context, call)
  })
  let turn = call.grant.turn_id
  let id = send_record.request_id(turn, call.id)
  use question <- result.try(approvals.find_question(context.database, id))
  case question {
    Some(q)
      if q.state == approvals.Approved
      && q.tool == call.tool
      && q.turn_id == turn
    -> {
      use <- bool.guard(target.shown(q.arguments) != call.arguments, Ok(Nil))
      let action = Call(..call, arguments: q.arguments)
      case held_call.close(context, action, Allowed(id, who.person), text) {
        Ok(Nil) -> Ok(Nil)
        Error(held_call.Stored(why)) if why == approvals.AlreadyUsed -> Ok(Nil)
        Error(held_call.Stored(why)) -> Error(why)
        Error(held_call.Claim(_)) -> Error(approvals.TryAgain)
      }
    }
    None | Some(_) -> Ok(Nil)
  }
}

/// Only the exact file that created the question may withdraw its unused yes.
pub fn cancel_list(
  context: Context,
  call: Call,
) -> Result(Nil, approvals.Refusal) {
  let turn = call.grant.turn_id
  let db = context.database
  let id = send_record.request_id(turn, call.id)
  use question <- result.try(approvals.find_question(db, id))
  let approved = case question {
    Some(q) ->
      q.turn_id == turn
      && q.tool == caller.call_tools
      && q.state == approvals.Approved
    None -> False
  }
  use <- bool.guard(!approved, Ok(Nil))
  case
    mcp_calls.find_call(
      db,
      turn,
      call.id,
      call.tool,
      call.arguments,
      None,
      None,
    )
  {
    Ok(mcp_calls.Finished(_)) ->
      approvals.cancel(approvals.postgres(db), id, turn)
      |> result.replace(Nil)
    Ok(mcp_calls.New)
    | Ok(mcp_calls.Reused)
    | Ok(mcp_calls.Unfinished)
    | Ok(mcp_calls.TooMany) -> Ok(Nil)
    Error(mcp_calls.TryAgain) -> Error(approvals.TryAgain)
    Error(mcp_calls.Broken(detail)) -> Error(approvals.Failed(detail))
  }
}

pub fn refusal(
  context: Context,
  who: Caller,
  call: Call,
  text: String,
) -> Response {
  case deny(context, who, call, text) {
    Ok(Nil) -> send_reply.done(text)
    Error(why) if why == approvals.NotDecided -> send_reply.waiting()
    Error(why) -> reply.approvals_failed(why)
  }
}

fn same_routes(
  before: List(#(String, mcp_hub.Tool)),
  after: List(#(String, mcp_hub.Tool)),
) -> Bool {
  case before, after {
    [], [] -> True
    [#(a, old), ..left], [#(b, new), ..right] ->
      a == b && old.place == new.place && same_routes(left, right)
    _, _ -> False
  }
}

pub fn checked(
  context: Context,
  mcp: McpTools,
  who: Caller,
  call: Call,
  references: List(String),
  missing: fn(String) -> String,
  next: fn(
    List(#(String, mcp_hub.Tool)),
    Option(Plan),
    fn(fn() -> Response) -> Response,
  ) -> Response,
) -> Response {
  let resolve = resolve(who, mcp.catalog, mcp.keys, _)
  let read = fn() {
    use tools <- result.try(
      list.try_map(references, fn(ref) {
        use tool <- result.map(resolve(ref))
        #(ref, tool)
      }),
    )
    use owner <- result.map(plan(
      context,
      call.grant.turn_id,
      canonical(call.id),
      call.tool,
      resolve,
    ))
    #(tools, owner)
  }
  let refuse = fn(reason) {
    case reason {
      Unavailable -> reply.problem("try_again", 503)
      Missing(ref) -> refusal(context, who, call, missing(ref))
      Changed -> refusal(context, who, call, held_call.reused_text)
      Disconnected(server) ->
        refusal(
          context,
          who,
          call,
          person_key.no_key_to_string(person_key.NotConnected(server)),
        )
    }
  }
  case read() {
    Error(why) -> refuse(why)
    Ok(#(tools, owner)) -> {
      let recheck = fn(proceed) {
        case read() {
          Error(why) -> refuse(why)
          Ok(#(now, current)) -> {
            use <- bool.lazy_guard(
              owner != current || !same_routes(tools, now),
              fn() { refuse(Changed) },
            )
            proceed()
          }
        }
      }
      let response = next(tools, owner, recheck)
      recheck(fn() { response })
    }
  }
}
