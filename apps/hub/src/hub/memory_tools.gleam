//// The memory tools of a turn: the agent recalls, and the personal one
//// remembers for its person. Rights and texts are those of
//// `memory`.

import api_keys
import approvals
import audit
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/answer
import hub/context.{type Context, Context}
import hub/gateway
import hub/held_call.{type Allowed, type Call}
import hub/key_session
import hub/memory_consent
import hub/memory_recall
import hub/outside
import hub/paying_session
import hub/person_calls
import hub/reply
import hub/send_record
import hub/send_reply
import hub/turn_access
import hub/unasked
import hub/written_agent.{type Answering}
import memory
import people
import person_autonomy
import pog
import rights.{type SessionRight}
import sessions
import storage
import wisp.{type Response}

const text_shape =
  "not remembered: the arguments must be an object with the string \"text\" alone"

const text_rules =
  "not remembered: the text must have 1 to 4000 characters and not be blank"

const hidden_text =
  "not remembered: the text holds invisible or direction-changing characters, and nobody could see what is kept"

const gone_text = "not remembered: the right to do this is gone"

const deleted_text = "not remembered again: the person deleted it"

/// Whether this module runs the tool.
pub fn is_ours(tool: String) -> Bool {
  tool == memory_consent.recall_tool || tool == memory_consent.remember_tool
}

/// Memory tools in a claim, subject to its agent, session right and payer.
pub fn offered(
  context: Context,
  session_id: String,
  right: SessionRight,
  written: Option(Answering),
) -> Result(List(String), access.Obstacle) {
  use <- bool.guard(context.reports != [], Ok([]))
  case scope(right, option.map(written, fn(one) { one.version })) {
    Some(memory.Everywhere) | Some(memory.InAgent(_)) ->
      of_person(context, session_id)
    Some(memory.InTeam(_)) -> Ok([memory_consent.recall_tool])
    None -> Ok([])
  }
}

fn scope(right: SessionRight, pinned: Option(String)) -> Option(memory.Where) {
  case pinned, right.team {
    None, None -> Some(memory.Everywhere)
    None, Some(team) -> Some(memory.InTeam(string.replace(team, "team/", "")))
    Some(version), None -> {
      let own = "personal/" <> right.person
      case written_agent.pinned_address(version) {
        Some(address) if address.scope == own ->
          Some(memory.InAgent(address.name))
        Some(_) | None -> None
      }
    }
    Some(_), Some(_) -> None
  }
}

fn of_person(
  context: Context,
  session_id: String,
) -> Result(List(String), access.Obstacle) {
  use paying <- result.try(
    paying_session.of(context.database, session_id)
    |> result.replace_error(access.Unknown),
  )
  case api_keys.payer(context.database, session_id: paying) {
    Ok(None) -> Ok([memory_consent.recall_tool, memory_consent.remember_tool])
    Ok(Some(_)) -> Ok([])
    Error(trouble) -> {
      key_session.log(trouble)
      Error(access.Unknown)
    }
  }
}

/// Runs a call of one of our tools that the grant of the turn has.
pub fn run(context: Context, call: Call) -> Response {
  use right <- turn_access.require_claim(context, call.grant)
  case
    scope(right, call.grant.written_agent),
    call.tool == memory_consent.recall_tool
  {
    Some(memory.InTeam(_) as where), True ->
      memory_recall.run(context, right.person, where, call.arguments)
    Some(memory.InTeam(_)), False -> reply.problem("tool_denied", 403)
    Some(memory.Everywhere as where), recalling
    | Some(memory.InAgent(_) as where), recalling
    -> {
      use <- turn_access.require_no_key(context, call.grant)
      case recalling {
        True -> memory_recall.run(context, right.person, where, call.arguments)
        False -> remember(context, right.person, where, call)
      }
    }
    None, _ -> reply.problem("tool_denied", 403)
  }
}

/// Respect the conversation's consent policy, including pending decisions.
fn remember(
  context: Context,
  person: String,
  where: memory.Where,
  call: Call,
) -> Response {
  let agent = case where {
    memory.InAgent(name) -> Some(name)
    memory.Everywhere | memory.InTeam(_) -> None
  }
  case answer.personal(call.arguments) {
    Error(_) -> send_reply.done(text_shape)
    Ok(text) -> {
      // Nobody is asked about a text that cannot be stored.
      use <- bool.guard(
        memory.check_text(text) != Ok(Nil),
        send_reply.done(text_rules),
      )
      use asked <- held_call.asked(context, call)
      use governed <- person_calls.governed(context, call.grant.session_id)
      let settled =
        asked != None || person_calls.asks_about(governed, person_autonomy.Mem)
      let session_id = call.grant.session_id
      case unasked.way(context, session_id, governed, settled:) {
        Error(unread) -> {
          wisp.log_warning("remember: " <> outside.detail(unread))
          reply.problem("try_again", 503)
        }
        // As `held_call` refuses it where a person is asked.
        Ok(unasked.AtOnce(outside:)) ->
          case gateway.hides(text) {
            True -> send_reply.done(hidden_text)
            False ->
              store(
                context,
                person,
                agent,
                call,
                text,
                Inline(governed, outside),
              )
          }
        Ok(unasked.AskFirst) -> {
          use allowed <- held_call.run(
            context,
            call,
            view: held_call.view(text),
          )
          store(context, person, agent, call, text, Approved(allowed))
        }
      }
    }
  }
}

type Consent {
  Inline(governed: person_calls.Governed, outside: Bool)
  Approved(allowed: Allowed)
}

type Failure {
  NoAnswer(detail: String)
  Broken(detail: String)
}

/// Stop and erasure use the same session fence. The fact, its audit and any
/// one-use approval must all commit before they can pass that fence.
fn store(
  context: Context,
  person: String,
  agent: Option(String),
  call: Call,
  text: String,
  consent: Consent,
) -> Response {
  let saved = {
    use tx <- storage.transaction(context.database, database_failure)
    let joined = Context(..context, database: tx)
    case begin(joined, call, consent) {
      // A stale automatic yes may have been reopened. Commit that transition,
      // without writing a fact or spending the yes.
      Error(refusal) -> Ok(Error(refusal))
      Ok(Nil) -> {
        use #(fresh, answer) <- result.try(persist(
          tx,
          person,
          agent,
          call,
          text,
        ))
        complete(joined, call, person, consent, fresh, answer)
        |> result.replace(Ok(answer))
      }
    }
  }
  case saved {
    Ok(Ok(answer)) -> send_reply.done(answer)
    Ok(Error(refusal)) -> held_call.not_begun(context, call, refusal)
    Error(NoAnswer(detail:)) -> {
      wisp.log_warning("remember: " <> detail)
      reply.problem("try_again", 503)
    }
    Error(Broken(detail:)) -> reply.defect("remember: " <> detail)
  }
}

fn begin(
  context: Context,
  call: Call,
  consent: Consent,
) -> Result(Nil, held_call.Failure) {
  let grant = call.grant
  case consent {
    // The approval transaction locks the claim and spends the yes. Joined here,
    // its locks and writes stay with the outer transaction through the insert.
    Approved(allowed) -> held_call.begin(context, call, allowed)
    Inline(..) ->
      sessions.lock_claim(
        context.database,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
      |> result.replace(Nil)
      |> result.map_error(held_call.Claim)
  }
}

fn persist(
  tx: pog.Connection,
  person: String,
  agent: Option(String),
  call: Call,
  text: String,
) -> Result(#(Bool, String), Failure) {
  // Disable holds the person first. With the claim already locked, do not
  // wait on that row. The memory adapter checks standing under the share lock.
  use present <- result.try(case access.is_local(person) {
    True -> Ok(True)
    False ->
      people.try_hold_person(tx, person) |> result.map_error(database_failure)
  })
  use <- bool.guard(!present, Ok(#(False, gone_text)))
  let key = send_record.request_id(call.grant.turn_id, call.id)
  let digest = crypto.hash(crypto.Sha256, <<key:utf8>>)
  let record_id = "mem-" <> string.lowercase(bit_array.base16_encode(digest))
  let saved =
    memory.remember_in(
      memory.postgres(tx),
      person:,
      record_id:,
      turn_id: call.grant.turn_id,
      text:,
      agent:,
    )
  let answer = "remembered, id: " <> record_id
  case saved {
    Ok(memory.Applied) -> Ok(#(True, answer))
    Ok(memory.Repeated) -> Ok(#(False, answer))
    Error(memory.Invalid(_)) -> Ok(#(False, text_rules))
    Error(memory.IdReused) -> Ok(#(False, held_call.reused_text))
    Error(memory.Deleted) -> Ok(#(False, deleted_text))
    Error(memory.NotFound) | Error(memory.Denied) -> Ok(#(False, gone_text))
    Error(memory.TryAgain(detail:)) -> Error(NoAnswer(detail))
    Error(memory.Failed(detail:)) -> Error(Broken(detail))
    Error(memory.IndexNotReady) -> Error(Broken("a write asked for the index"))
  }
}

fn complete(
  context: Context,
  call: Call,
  person: String,
  consent: Consent,
  fresh: Bool,
  answer: String,
) -> Result(Nil, Failure) {
  case consent, fresh {
    Inline(..), False -> Ok(Nil)
    Inline(governed, outside), True ->
      unasked.record_call(
        context,
        context.database,
        governed,
        person_autonomy.Mem,
        call,
        person:,
        outside:,
      )
      |> result.replace_error(NoAnswer("not recorded"))
    Approved(allowed), _ -> {
      let entry =
        send_record.entry(
          call.grant.turn_id,
          allowed.request_id,
          allowed.person,
          "send.finished",
          audit.Done,
        )
      send_record.store_result(
        context,
        call.grant.turn_id,
        call.id,
        answer,
        entry,
      )
      |> result.map_error(fn(refusal) {
        case refusal == approvals.TryAgain {
          True -> NoAnswer("approval result not saved")
          False -> Broken(string.inspect(refusal))
        }
      })
    }
  }
}

fn database_failure(failure: storage.Failure) -> Failure {
  case failure {
    storage.Unavailable -> NoAnswer("no answer from the database")
    storage.Constraint(name:) -> Broken("constraint " <> name)
    storage.Defect(detail:) -> Broken(detail)
  }
}
