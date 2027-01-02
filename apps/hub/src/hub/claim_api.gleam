//// Claim a turn with its answering agent and scoped engine token.
//// Build the grant outside any transaction, then recheck admission and Stop.

import gleam/bool
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/access
import hub/agent_powers
import hub/card_blocked
import hub/context.{type Context}
import hub/goal_check
import hub/mcp/tools_api
import hub/memory_tools
import hub/model_choice
import hub/model_profile
import hub/opening
import hub/own_instructions
import hub/people_first
import hub/personal_tools
import hub/reply
import hub/send
import hub/shared_grant
import hub/shared_thread
import hub/split_claim
import hub/split_guard
import hub/split_rights
import hub/stalls
import hub/task_reply
import hub/trigger_script
import hub/turn_access
import hub/turn_sandbox
import hub/wake_tool
import hub/wiki_tools
import hub/worktree_claim
import hub/written_agent.{type Answering}
import identity
import mcp_hub
import models
import rights.{type SessionRight}
import session_sandboxes
import sessions
import wisp.{type Request, type Response}

/// Only a live retry may get a new signed token. A turn that began without a
/// sandbox gets none later, also when the installation has them by now.
pub fn claim(request: Request, context: Context) -> Response {
  use key <- turn_access.require_key(request)
  use turns <- people_first.claimable(request, context.turns)
  let claim =
    sessions.claim_turn(
      turns,
      claim_key: key,
      lease_seconds: context.claim_seconds,
      sandboxes: case access.sandbox(context) {
        Some(_) -> sessions.with_sandboxes
        None -> sessions.without_sandboxes
      },
    )
  case claim {
    Error(refusal) -> reply.refuse(refusal)
    Ok(sessions.NothingToClaim) -> wisp.response(204)
    Ok(sessions.Claimed(
      turn_id:,
      session_id:,
      question:,
      claim_number:,
      sandbox_name:,
    )) -> {
      let give_up = give_up(context, turn_id, claim_number, _)
      case access.may_start_work(context, session_id) {
        Error(access.Unknown) -> reply.problem("try_again", 503)
        Error(access.NotActive) -> give_up("person_not_active")
        Error(access.KeyEnded) -> give_up("key_ended")
        Ok(right) -> {
          use <- shared_thread.or_claim(
            context,
            session_id,
            turn_id,
            claim_number,
            question,
            right,
            give_up,
          )
          use <- with_its_reports(context, turn_id, claim_number)
          let own = case context.reports {
            [_, ..] -> Ok(True)
            [] -> turn_sandbox.is_own(context, right, turn_id, sandbox_name)
          }
          case own {
            Error(_) -> reply.problem("try_again", 503)
            Ok(False) -> give_up("no_own_sandbox")
            Ok(True) ->
              case
                written_agent.at_claim(
                  context,
                  right,
                  session_id,
                  turn_id,
                  claim_number,
                )
              {
                Ok(written) ->
                  split_claim.check(
                    context,
                    session_id,
                    right,
                    turn_id,
                    written,
                    give_up,
                    fn(splits) {
                      let instructions =
                        own_instructions.at_claim(
                          context,
                          right,
                          session_id,
                          turn_id,
                          claim_number,
                          written,
                        )
                      case
                        memory_tools.offered(
                          context,
                          session_id,
                          right,
                          written,
                        ),
                        wake_tool.offered(
                          context,
                          session_id,
                          right,
                          sandbox_name,
                        ),
                        personal_tools.offered(
                          context,
                          right,
                          session_id,
                          turn_id,
                          option.is_some(written),
                        ),
                        instructions,
                        wiki_tools.offered(
                          context,
                          session_id,
                          right.person,
                          right.team,
                        )
                      {
                        Ok(memory),
                          Ok(schedule),
                          Ok(personal),
                          Ok(instructions),
                          Ok(pages)
                        ->
                          grant(
                            context,
                            turn_id,
                            session_id,
                            claim_number,
                            question,
                            sandbox_name,
                            right,
                            written,
                            splits,
                            list.flatten([memory, schedule, personal, pages]),
                            instructions,
                          )
                        _, _, _, _, _ -> reply.problem("try_again", 503)
                      }
                    },
                  )
                Error(written_agent.NotThere) -> give_up("agent_not_available")
                Error(written_agent.Unknown) -> reply.problem("try_again", 503)
              }
          }
        }
      }
    }
  }
}

/// Another agent must not continue the journal of a turn.
fn with_its_reports(
  context: Context,
  turn_id: String,
  claim_number: Int,
  next: fn() -> Response,
) -> Response {
  case opening.has_reports_of_now(context, turn_id, claim_number) {
    Ok(True) -> next()
    Ok(False) -> give_up(context, turn_id, claim_number, "reports_changed")
    Error(_) -> reply.problem("try_again", 503)
  }
}

/// Settles an unclaimable turn so the engine can ask for the next one.
fn give_up(
  context: Context,
  turn_id: String,
  claim_number: Int,
  code: String,
) -> Response {
  case sessions.fail_turn(context.turns, turn_id:, claim_number:, code:) {
    Ok(_) -> wisp.response(204)
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn grant(
  context: Context,
  turn_id: String,
  session_id: String,
  claim_number: Int,
  question: String,
  sandbox_name: String,
  right: SessionRight,
  written: Option(Answering),
  splits: Bool,
  personal_tools: List(String),
  instructions: String,
) -> Response {
  let #(agent, tools) = case context.reports {
    [] -> #("personal", [])
    [_, ..] -> #("compare_reports", [mcp_hub.read_tool])
  }
  // Keep the paid route in replacement claims; check the provider at dispatch.
  let personal_tools = case right.team, context.reports {
    None, [] -> [agent_powers.ask_agent, ..personal_tools]
    _, _ -> personal_tools
  }
  use tools, personal_tools, executor <- split_guard.for_executor(
    context,
    session_id,
    turn_id,
    offered(context, tools, splits),
    personal_tools,
  )
  use check <- goal_check.of_claim(
    context,
    session_id,
    turn_id,
    claim_number,
    right,
  )
  use context <- model_choice.at_claim(context, session_id, turn_id, give_up(
    context,
    turn_id,
    claim_number,
    _,
  ))
  let other = turn_sandbox.is_other(context, right, turn_id, sandbox_name)
  use personal_tools <- task_reply.of_claim(
    context,
    turn_id,
    right.team,
    other || sandbox_name == session_sandboxes.turn_name(turn_id),
    personal_tools,
  )
  // A helper reports to its lead: it does not end a card itself.
  let #(markers, offered) =
    list.filter(personal_tools, fn(name) {
      !executor || name != card_blocked.tool
    })
    |> list.partition(fn(name) { name == "skills_read_only" })
  let tools =
    agent_powers.granted(
      option.map(written, fn(written) { written.agent }),
      list.append(tools, offered),
      for_servers: tools_api.is_ours,
    )
  let tools = list.append(markers, tools)
  let grant =
    identity.Grant(
      turn_id:,
      session_id:,
      claim_number:,
      agent:,
      model: context.model,
      tools:,
      written_agent: option.map(written, fn(written) { written.version }),
    )
  let sandbox_name = case agent_powers.has_sandbox(grant) {
    True -> sandbox_name
    False -> ""
  }
  let card =
    right.team != None || list.contains(personal_tools, task_reply.tool)
  let home = turn_sandbox.home(card, other, turn_id, sandbox_name)
  let sandbox = turn_sandbox.granted(context, sandbox_name, home)
  use advice <- split_rights.of_claim(context, right, written, tools)
  use script <- trigger_script.of_claim(context, session_id, turn_id)
  let outside = check != [] || script != []
  use worktree, switches <- worktree_claim.of_claim(
    context,
    grant,
    right,
    question,
    home,
    eligible: !executor,
    may_switch: !outside,
  )
  use <- stalls.outside(context.database, turn_id, outside || switches)
  case
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      grant:,
      lifetime_seconds: context.turn_seconds,
    )
  {
    Error(refusal) -> reply.defect("turn token: " <> string.inspect(refusal))
    Ok(token) -> {
      use <- deliver(context, grant)
      reply.ok(
        list.append(
          [
            #("turn_id", json.string(turn_id)),
            #("question", json.string(question)),
            #("model", json.string(context.model)),
            #(
              "model_profile",
              json.string(model_profile.name(context.model_profile)),
            ),
            #("sees_images", json.bool(models.image_tokens(context.route) > 0)),
            #("tools", json.array(tools, json.string)),
            #("reports", json.array(context.reports, json.string)),
            #("sandbox", sandbox),
            #("agent", json.nullable(written, written_agent.to_json)),
            #("own_instructions", json.string(instructions)),
            #("token", json.string(token)),
            #("claim_seconds", json.int(context.claim_seconds)),
          ],
          list.flatten([check, script, advice, worktree]),
        ),
        200,
      )
    }
  }
}

/// Fence the assembled claim or replay before handing out any credentials.
fn deliver(
  context: Context,
  grant: identity.Grant,
  next: fn() -> Response,
) -> Response {
  split_claim.deliver(
    context,
    grant,
    give_up(context, grant.turn_id, grant.claim_number, _),
    next,
  )
}

const controls = [agent_powers.split_task, agent_powers.control_executor]

fn offered(
  context: Context,
  tools: List(String),
  splits: Bool,
) -> List(String) {
  let tools = send.granted(context, tools)
  case splits {
    True -> list.append(tools, controls)
    False -> tools
  }
}

/// Keeps the turn with its engine for another lease. A turn may outlast its
/// token, so an engine also gets a new one with the same rights. A shared
/// thread gets one only while its channel is still shared.
pub fn renew(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- turn_access.require_turn_or_shared(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use _ <- turn_access.require_claim(context, grant)
  let running = #("state", json.string("running"))
  let may_renew =
    reply.has_engine_proof(request, context.engine_token)
    && {
      grant.agent != shared_grant.agent
      || shared_thread.may_hear(context, grant.session_id) == Ok(True)
    }
  use <- bool.guard(!may_renew, reply.ok([running], 200))
  case
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      grant:,
      lifetime_seconds: context.turn_seconds,
    )
  {
    Error(refusal) -> reply.defect("turn token: " <> string.inspect(refusal))
    Ok(token) -> reply.ok([running, #("token", json.string(token))], 200)
  }
}
