//// Claim a turn with its answering agent and scoped engine token.
////
//// Build the grant outside any transaction, then fence delivery against Stop.

import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/access
import hub/agent_chain
import hub/agent_powers
import hub/context.{type Context}
import hub/goal_check
import hub/mcp/tools_api
import hub/memory_tools
import hub/message_intake
import hub/model_choice
import hub/model_profile
import hub/opening
import hub/own_instructions
import hub/personal_tools
import hub/reply
import hub/send
import hub/shared_thread
import hub/split_guard
import hub/split_parts
import hub/split_rights
import hub/stalls
import hub/task_reply
import hub/trigger_script
import hub/turn_access
import hub/turn_sandbox
import hub/wake_tool
import hub/wiki_tools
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
  let claim =
    sessions.claim_turn(
      context.turns,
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
          // Without sandboxes, as with reports, the name is empty.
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
                  as_part(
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
                        memory_tools.offered(context, session_id, right.team),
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

/// An executor works only while its split is open, and never with more than the
/// lead. `next` hears whether this turn may split.
fn as_part(
  context: Context,
  session_id: String,
  right: SessionRight,
  turn_id: String,
  written: Option(Answering),
  give_up: fn(String) -> Response,
  next: fn(Bool) -> Response,
) -> Response {
  let again = fn() { reply.problem("try_again", 503) }
  case split_guard.split_of(context, session_id) {
    Error(split_guard.Unread) -> again()
    Ok(None) -> split_rights.offered(context, right, session_id, again, next)
    Ok(Some(split)) -> {
      let version = option.map(written, fn(answer) { answer.version })
      case agent_chain.check(context, right, session_id, turn_id, version) {
        Ok(_) -> next(False)
        Error(agent_chain.Unknown) -> again()
        Error(agent_chain.Denied) ->
          case split_guard.may_work(context, split) {
            Error(split_guard.Unread) -> again()
            Ok(False) -> give_up(split_parts.over_code)
            Ok(True) -> give_up("agent_not_available")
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

/// The person may not have this turn any more, so no engine gets it. The engine
/// hears that there is nothing to do and asks for the next one.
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

/// An empty `sandbox_name` grants no sandbox.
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
  // A replacement claim must preserve the paid route even before the
  // provider reconnects. Check provider availability at dispatch instead.
  let personal_tools = case right.team, context.reports {
    None, [] -> [agent_powers.ask_agent, ..personal_tools]
    _, _ -> personal_tools
  }
  use tools, personal_tools <- split_guard.for_executor(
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
  // A queued cycle acquires its task binding in goal_check, not at enqueue.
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
  let #(markers, offered) =
    list.partition(personal_tools, fn(name) { name == "skills_read_only" })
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
  let sandbox = case access.sandbox(context), sandbox_name {
    None, _ | Some(_), "" -> json.null()
    Some(launcher), name ->
      json.object([
        #("url", json.string(launcher.url)),
        #("name", json.string(name)),
        #("key", json.string(launcher.key(name))),
        #("home", json.string(turn_sandbox.home(card, other, turn_id, name))),
      ])
  }
  use advice <- split_rights.of_claim(context, right, written, tools)
  use script <- trigger_script.of_claim(context, session_id, turn_id)
  use <- stalls.outside(context.database, turn_id, check != [] || script != [])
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
          list.flatten([check, script, advice]),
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
  let admitted = case grant.written_agent {
    None -> Ok(Nil)
    Some(_) -> message_intake.admit_claim(context.database, grant)
  }
  case admitted {
    Error(refusal) -> reply.refuse(refusal)
    Ok(Nil) -> {
      let fail = give_up(context, grant.turn_id, grant.claim_number, _)
      case turn_access.split_is_open(context, grant) {
        Ok(True) -> next()
        Ok(False) -> fail("agent_not_available")
        Error(_) -> reply.problem("try_again", 503)
      }
    }
  }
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
