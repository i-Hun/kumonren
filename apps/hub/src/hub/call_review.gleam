//// The current policy of a named automatic reviewer. Both the model's
//// decision and the eventual use of an automatic yes pass this guard.

import approval_rules
import approvals
import autonomy_store
import browser
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/approval_target
import hub/autonomy_api
import hub/ceiling
import hub/claimed_meter
import hub/context.{type Context}
import hub/group_review.{type Coverage, Coverage}
import hub/mcp/caller
import hub/paying_session
import hub/person_calls
import hub/send_record
import identity
import mcp_calls
import mcp_hub
import mcp_plans
import people
import person_autonomy.{type Aspect, AskMe, Final, Send, Undo}
import pog
import rights
import storage

pub fn browser_change(tool: String) -> Option(Aspect) {
  case tool {
    "browser_sign_in" -> Some(Final)
    "browser_click" | "browser_type" -> Some(Undo)
    _ -> None
  }
}

/// The defaults of a mode already determine whether to ask. A chosen restriction or
/// the installation ceiling requires a person rather than a named reviewer.
pub fn human_policy(
  level: person_autonomy.Level,
  governed: person_calls.Governed,
  tool: String,
  aspect: Option(Aspect),
) -> Bool {
  use <- bool.guard(
    option.map(aspect, person_autonomy.locked(level, _))
      |> option.unwrap(False),
    True,
  )
  case governed {
    person_calls.ByLevel(..) -> False
    person_calls.ByPerson(resolved:, ..) | person_calls.ByProgram(resolved:) ->
      case dict.get(resolved.tools, tool) {
        Ok(value) -> value == AskMe
        Error(Nil) ->
          option.map(aspect, list.contains(resolved.chosen_asks, _))
          |> option.unwrap(False)
      }
  }
}

/// The caller holds the session and claim. Keep all settings in force until the
/// decision or spend commits, using the writers' locks and this same connection.
pub fn automatic(
  context: Context,
  tx: pog.Connection,
  grant: identity.Grant,
  coverage: Option(Coverage),
) -> Result(Bool, approvals.Refusal) {
  case coverage {
    None -> Ok(False)
    Some(Coverage(asking:, covered:, together:)) -> {
      use _ <- result.try(approval_rules.hold(tx) |> result.map_error(refusal))
      use rules <- result.try(
        approval_rules.list(tx) |> result.map_error(refusal),
      )
      use <- bool.guard(
        !nominated(rules, asking)
          || list.any(covered, fn(tool) {
          case approval_rules.approvers(rules, tool) {
            None -> False
            Some(approvers) ->
              !list.contains(approvers, approval_rules.automatic)
          }
        }),
        Ok(False),
      )
      use governed <- result.try(
        locked_policy(context, tx, grant.session_id)
        |> result.replace_error(approvals.TryAgain),
      )
      use context <- result.try(
        ceiling.held(context, tx, grant.session_id)
        |> result.replace_error(approvals.TryAgain),
      )
      let level = autonomy_api.level(context)
      let mcp = list.any(covered, string.contains(_, "/"))
      let aspect = fn(tool) {
        case tool {
          "send" -> Some(Send)
          _ -> browser_change(tool)
        }
      }
      case mcp {
        False ->
          Ok(
            !list.any(covered, fn(tool) {
              human_policy(level, governed, tool, aspect(tool))
            }),
          )
        True -> {
          use _ <- result.try(
            mcp_hub.hold_catalog(tx) |> result.map_error(refusal),
          )
          use right <- result.try(
            claimed_meter.session_right(
              rights.in_transaction(tx),
              grant.session_id,
            )
            |> result.replace_error(approvals.TryAgain),
          )
          let scopes = caller.scopes(right, grant)
          let catalog = mcp_hub.catalog(tx)
          permits(covered, fn(tool) {
            case string.contains(tool, "/") {
              True -> {
                use #(alone, kind) <- result.map(marked(catalog, scopes, tool))
                { alone && together }
                || human_policy(level, governed, tool, kind)
              }
              False -> Ok(human_policy(level, governed, tool, aspect(tool)))
            }
          })
        }
      }
    }
  }
}

pub fn active_humans(
  tx: pog.Connection,
  approvers: List(String),
) -> Result(List(String), approvals.Refusal) {
  approvers
  |> list.filter(fn(id) { id != approval_rules.automatic })
  |> list.sort(string.compare)
  |> list.try_fold([], fn(active, person) {
    use available <- result.map(
      people.lock_active(tx, person_id: person)
      |> result.replace_error(approvals.TryAgain),
    )
    case available {
      True -> [person, ..active]
      False -> active
    }
  })
  |> result.map(list.reverse)
}

/// A human answer for a plan is not an automatic decision. Otherwise its
/// delegated authorization must still satisfy the current policy.
pub fn plan_automatic(
  context: Context,
  tx: pog.Connection,
  grant: identity.Grant,
  plan_id: String,
  call_id: String,
  tool: String,
  arguments: String,
) -> Result(Bool, approvals.Refusal) {
  use recorded <- result.try(
    approval_rules.automatically_answered(tx, plan_id)
    |> result.map_error(refusal),
  )
  use <- bool.guard(!recorded, Ok(True))
  use _ <- result.try(approval_rules.hold(tx) |> result.map_error(refusal))
  use asked <- result.try(
    approval_rules.asked_of(tx, plan_id) |> result.map_error(refusal),
  )
  use humans <- result.try(active_humans(tx, asked))
  use <- bool.guard(humans == [], Ok(False))
  use covered <- result.try(coverage(
    tx,
    grant.turn_id,
    call_id,
    tool,
    arguments,
  ))
  automatic(context, tx, grant, covered)
}

/// The same lock protects global, individual tool and conversation choices.
fn locked_policy(
  context: Context,
  tx: pog.Connection,
  session: String,
) -> Result(person_calls.Governed, person_calls.Unread) {
  use root <- result.try(
    paying_session.of(tx, session) |> result.replace_error(person_calls.Unread),
  )
  use right <- result.try(
    claimed_meter.session_right(rights.in_transaction(tx), root)
    |> result.replace_error(person_calls.Unread),
  )
  use Nil <- result.try(case right.team {
    Some(_) -> Ok(Nil)
    None ->
      autonomy_store.lock(tx, person: right.person)
      |> result.replace_error(person_calls.Unread)
  })
  person_calls.of_right(context, tx, right, root)
}

fn nominated(rules: List(approval_rules.Rule), asking: List(String)) -> Bool {
  asking != []
  && list.all(asking, fn(tool) {
    case approval_rules.approvers(rules, tool) {
      Some(approvers) -> list.contains(approvers, approval_rules.automatic)
      None -> False
    }
  })
}

fn permits(
  tools: List(String),
  needs_person: fn(String) -> Result(Bool, approvals.Refusal),
) -> Result(Bool, approvals.Refusal) {
  case tools {
    [] -> Ok(True)
    [tool, ..rest] -> {
      use blocked <- result.try(needs_person(tool))
      use <- bool.guard(blocked, Ok(False))
      permits(rest, needs_person)
    }
  }
}

fn marked(
  catalog: mcp_hub.Catalog,
  scopes: List(String),
  tool: String,
) -> Result(#(Bool, Option(Aspect)), approvals.Refusal) {
  use found <- result.map(
    mcp_hub.describe_tool(catalog, scopes, tool)
    |> result.replace_error(approvals.TryAgain),
  )
  case found.mode == mcp_hub.ask_alone, found.mode == mcp_hub.ask {
    True, _ -> #(True, Some(Final))
    False, True -> #(False, Some(Undo))
    False, False -> #(False, None)
  }
}

/// The approval subset nominates the approver; for a dependent plan the
/// current restrictions of every step govern. An unbound group is human-only.
pub fn coverage(
  db: pog.Connection,
  turn: String,
  call_id: String,
  tool: String,
  arguments: String,
) -> Result(Option(Coverage), approvals.Refusal) {
  use <- bool.lazy_guard(tool == caller.call_tools, fn() {
    group(db, turn, call_id, arguments)
  })
  let own = case
    tool == "send"
    || list.contains(browser.tools, tool)
    || string.contains(tool, "/")
  {
    True -> Some(Coverage([tool], [tool], False))
    False -> None
  }
  use <- bool.guard(!string.contains(tool, "/"), Ok(own))
  let owner = approval_target.plan(arguments)
  case owner {
    Some(id) -> {
      use step <- result.try(
        mcp_plans.step_receipt(db, turn, call_id)
        |> result.map_error(mcp_refusal),
      )
      case step {
        Some(#(root, receipt)) -> {
          use <- bool.guard(id != send_record.request_id(turn, root), Ok(None))
          use parent <- result.map(approvals.find_question(db, id))
          member_of(parent, root, call_id, tool, Some(receipt), None)
        }
        None -> Ok(None)
      }
    }
    None ->
      case string.split(call_id, "/") |> list.reverse {
        [suffix, first, ..rest] -> {
          use <- bool.guard(int.parse(suffix) == Error(Nil), Ok(own))
          let root = list.reverse([first, ..rest]) |> string.join("/")
          let id = send_record.request_id(turn, root)
          use parent <- result.try(approvals.find_question(db, id))
          use <- bool.guard(parent == None, Ok(own))
          use receipt <- result.map(
            mcp_plans.list_receipt(db, turn, root)
            |> result.map_error(mcp_refusal),
          )
          member_of(parent, root, call_id, tool, receipt, own)
        }
        _ -> Ok(own)
      }
  }
}

fn member_of(
  parent: Option(approvals.Question),
  root: String,
  call_id: String,
  tool: String,
  receipt: Option(String),
  otherwise: Option(Coverage),
) -> Option(Coverage) {
  case parent {
    Some(parent) if parent.tool == caller.call_tools -> {
      use receipt <- option.then(receipt)
      let number =
        string.drop_start(call_id, string.length(root) + 1)
        |> string.split("/")
        |> list.first
        |> result.try(int.parse)
      use number <- option.then(option.from_result(number))
      use <- bool.guard(!group_review.member(receipt, number, tool), None)
      group_review.coverage(receipt, parent.arguments) |> option.from_result
    }
    Some(_) | None -> otherwise
  }
}

fn group(
  db: pog.Connection,
  turn: String,
  call_id: String,
  arguments: String,
) -> Result(Option(Coverage), approvals.Refusal) {
  use receipt <- result.map(
    mcp_plans.list_receipt(db, turn, call_id) |> result.map_error(mcp_refusal),
  )
  use receipt <- option.then(receipt)
  group_review.coverage(receipt, arguments) |> option.from_result
}

fn mcp_refusal(refusal: mcp_calls.Refusal) -> approvals.Refusal {
  case refusal {
    mcp_calls.TryAgain -> approvals.TryAgain
    mcp_calls.Broken(detail:) -> approvals.Failed(detail)
  }
}

pub fn refusal(failure: storage.Failure) -> approvals.Refusal {
  case failure {
    storage.Unavailable -> approvals.TryAgain
    storage.Constraint(name:) -> approvals.Failed(name)
    storage.Defect(detail:) -> approvals.Failed(detail)
  }
}
