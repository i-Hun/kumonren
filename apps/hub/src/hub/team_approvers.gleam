//// Who may answer when the agent of a team asks only because a tool is
//// critical: every member and lead, not one of them. A rule that names people,
//// and a level or a limit that asks by itself, keep their own answerers.

import api_keys
import approval_rules.{type Rule}
import approvals
import autonomy_ceiling
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/autonomy
import hub/ceiling
import hub/claimed_meter
import hub/context.{type Context}
import hub/mcp/caller
import hub/paying_session
import identity
import mcp_hub
import pog
import rights
import rights_of_many

/// Add the current team writers to the conversation's answerers.
pub fn with_writers(
  database: pog.Connection,
  team: String,
  approvers: List(String),
) -> Result(List(String), approvals.Refusal) {
  rights_of_many.writers(database, team:)
  |> result.map(fn(members) { list.unique(list.append(approvers, members)) })
  |> result.replace_error(approvals.TryAgain)
}

/// `approvers` are those of the conversation. A question about `tools` that
/// only its team asks for gets the people of the team as well.
pub fn widened(
  context: Context,
  tx: pog.Connection,
  grant: identity.Grant,
  rules: List(Rule),
  tools: List(String),
  approvers: List(String),
) -> Result(List(String), approvals.Refusal) {
  let ruled =
    list.any(tools, fn(tool) { approval_rules.approvers(rules, tool) != None })
  use <- bool.guard(ruled || tools == [], Ok(approvers))
  use limited <- result.try(
    ceiling.of_session(context, tx, grant.session_id)
    |> result.replace_error(approvals.TryAgain),
  )
  use <- bool.guard(limited.autonomy != autonomy.Full, Ok(approvers))
  use root <- result.try(
    paying_session.of(tx, grant.session_id)
    |> result.replace_error(approvals.TryAgain),
  )
  use payer <- result.try(
    api_keys.payer(tx, session_id: root)
    |> result.replace_error(approvals.TryAgain),
  )
  use <- bool.guard(payer != None, Ok(approvers))
  use right <- result.try(
    claimed_meter.session_right(rights.in_transaction(tx), root)
    |> result.replace_error(approvals.TryAgain),
  )
  case right.team {
    None -> Ok(approvers)
    Some(team) -> {
      let scopes = caller.scopes(right, grant)
      let catalog = mcp_hub.catalog(tx)
      let critical =
        list.all(tools, fn(tool) {
          case mcp_hub.describe_tool(catalog, scopes:, reference: tool) {
            Ok(about) -> about.mode == mcp_hub.ask_alone
            Error(_) -> False
          }
        })
      use <- bool.guard(!critical, Ok(approvers))
      use enabled <- result.try(
        autonomy_ceiling.team_asks(tx, team)
        |> result.replace_error(approvals.TryAgain),
      )
      use <- bool.guard(!enabled, Ok(approvers))
      with_writers(tx, team, approvers)
    }
  }
}
