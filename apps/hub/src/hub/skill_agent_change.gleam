//// The personal skill changes of a live turn. A held change uses
//// the exact version and production move that the person saw.

import approvals
import autonomy_store
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/approval_target
import hub/context.{type Context, Context}
import hub/held_call.{type Allowed, type Call, Call}
import hub/outside
import hub/person_calls
import hub/reply
import hub/send_record
import hub/send_reply
import hub/skill_agent_history
import hub/skill_change_receipt
import hub/skill_write.{type Base, type Write, Base}
import identity
import mcp_calls
import sessions
import storage
import turn_progress
import wisp.{type Response}

const tool = "skills"

type Failure {
  Database(storage.Failure)
  Claim(sessions.Refusal)
  Approval(approvals.Refusal)
  Held(held_call.Failure)
  Write(skill_write.Failure)
  Unread
  NeedsApproval
  Repeated
  Unknown
}

pub fn call(
  context: Context,
  grant: identity.Grant,
  person: String,
  team: Option(String),
  id: String,
  write: Write,
) -> Response {
  use <- bool.guard(
    team != None,
    reply.problem(
      "the skills of a team are written only through review: use suggest",
      422,
    ),
  )
  let arguments = skill_change_receipt.arguments(write)
  let call = Call(grant, id, tool, arguments)
  case skill_change_receipt.read(context.database, grant, id, arguments) {
    Ok(mcp_calls.New) -> prepare(context, person, write, call)
    Ok(mcp_calls.Finished(text)) -> send_reply.done(text)
    Ok(mcp_calls.Unfinished) -> send_reply.unknown()
    Ok(mcp_calls.Reused) | Ok(mcp_calls.TooMany) -> reused()
    Error(failure) -> failed(Database(failure))
  }
}

fn prepare(
  context: Context,
  person: String,
  write: Write,
  call: Call,
) -> Response {
  let request = send_record.request_id(call.grant.turn_id, call.id)
  case approvals.find_question(context.database, request) {
    Error(failure) -> reply.approvals_failed(failure)
    Ok(Some(question)) -> {
      let base = {
        use routes <- result.try(
          approval_target.read(question.arguments) |> result.replace_error(Nil),
        )
        use resource <- result.try(
          approval_target.lookup(routes, "resource")
          |> result.replace_error(Nil),
        )
        json.parse(
          approval_target.shown(question.arguments),
          base_decoder(resource),
        )
        |> result.replace_error(Nil)
      }
      case base {
        Ok(base) -> {
          use call <- with_arguments(call.grant, call.id, write, base)
          use <- bool.guard(
            question.tool != tool || question.arguments != call.arguments,
            reused(),
          )
          held(context, person, write, call, base)
        }
        Error(_) -> reused()
      }
    }
    Ok(None) -> {
      case policy(context, call.grant.session_id) {
        Ok(#(asks, outside)) ->
          case must_ask(write, asks, outside) {
            True -> ask(context, person, write, call)
            False -> save(context, person, write, call, None)
          }
        Error(failure) -> failed(failure)
      }
    }
  }
}

fn policy(
  context: Context,
  session_id: String,
) -> Result(#(Bool, Bool), Failure) {
  use asks <- result.try(
    person_calls.for_skill(context, session_id) |> result.replace_error(Unread),
  )
  use reached <- result.map(
    outside.for_skill(context.database, session_id)
    |> result.map_error(fn(unread) {
      wisp.log_warning("skill change: " <> outside.detail(unread))
      Unread
    }),
  )
  #(asks, reached)
}

fn must_ask(write: Write, asks: Bool, outside: Bool) -> Bool {
  case write {
    skill_write.Create(..) -> asks
    skill_write.Patch(..) | skill_write.Undo(..) -> asks && outside
  }
}

fn ask(context: Context, person: String, write: Write, call: Call) -> Response {
  case write {
    skill_write.Create(..) ->
      reply.problem(
        "your person wants to be asked about a new skill: use the action suggest",
        422,
      )
    skill_write.Patch(..) | skill_write.Undo(..) ->
      case skill_write.base(context, person, write) {
        Ok(base) -> {
          use call <- with_arguments(call.grant, call.id, write, base)
          held(context, person, write, call, base)
        }
        Error(failure) -> failed(Write(failure))
      }
  }
}

fn base_decoder(resource: String) -> decode.Decoder(Base) {
  use version <- decode.field("version", decode.int)
  use moves <- decode.field("moves", decode.int)
  use destination <- decode.optional_field(
    "destination",
    None,
    decode.optional(decode.int),
  )
  decode.success(Base(resource, version, moves, destination))
}

fn with_arguments(
  grant: identity.Grant,
  id: String,
  write: Write,
  base: Base,
  next: fn(Call) -> Response,
) -> Response {
  let fields = case write {
    skill_write.Create(..) -> Error(Nil)
    skill_write.Undo(..) ->
      case base.destination {
        Some(version) ->
          Ok([
            #("action", json.string("undo")),
            #("destination", json.int(version)),
          ])
        None -> Error(Nil)
      }
    skill_write.Patch(old_text:, new_text:, file:, ..) ->
      Ok([
        #("action", json.string("patch")),
        #("old_text", json.string(old_text)),
        #("new_text", json.string(new_text)),
        #("file", json.string(file)),
      ])
  }
  case fields {
    Error(Nil) -> reused()
    Ok(fields) -> {
      let arguments =
        json.object([
          #("name", json.string(write.name)),
          #("version", json.int(base.version)),
          #("moves", json.int(base.moves)),
          ..fields
        ])
        |> json.to_string
      next(Call(
        grant,
        id,
        tool,
        approval_target.bind(arguments, "resource=" <> base.resource),
      ))
    }
  }
}

fn reused() -> Response {
  send_reply.done(held_call.reused_text)
}

fn held(
  context: Context,
  person: String,
  write: Write,
  call: Call,
  base: Base,
) -> Response {
  let view = case write {
    skill_write.Patch(old_text:, new_text:, file:, ..) ->
      held_call.view(old_text <> new_text <> file)
    skill_write.Create(..) | skill_write.Undo(..) -> held_call.ShowsAll
  }
  use allowed <- held_call.run(context, call, view:)
  save(context, person, write, call, Some(#(base, allowed)))
}

fn save(
  context: Context,
  person: String,
  write: Write,
  call: Call,
  approval: Option(#(Base, Allowed)),
) -> Response {
  let result = {
    use tx <- storage.transaction(context.database, Database)
    let context = Context(..context, database: tx)
    let Call(grant:, id:, ..) = call
    use _ <- result.try(
      sessions.lock_claim(
        tx,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
      |> result.map_error(Claim),
    )
    let arguments = skill_change_receipt.arguments(write)
    use earlier <- result.try(
      skill_change_receipt.start(tx, grant, id, arguments)
      |> result.map_error(Database),
    )
    use <- bool.guard(earlier != mcp_calls.New, case earlier {
      mcp_calls.New | mcp_calls.Reused | mcp_calls.TooMany -> Error(Repeated)
      mcp_calls.Finished(text) -> Ok(text)
      mcp_calls.Unfinished -> Error(Unknown)
    })
    // Settings and conversation words share this lock, which precedes registry
    // locks in erasure too. Inbox and history writes share the claim locks.
    use Nil <- result.try(
      autonomy_store.lock(tx, person:) |> result.map_error(Database),
    )
    use Nil <- result.try(case approval {
      Some(#(_, allowed)) ->
        held_call.begin(context, call, allowed) |> result.map_error(Held)
      None -> {
        use question <- result.try(
          approvals.find_question(tx, send_record.request_id(grant.turn_id, id))
          |> result.map_error(Approval),
        )
        bool.guard(question != None, Error(Repeated), fn() { Ok(Nil) })
      }
    })
    use fresh <- result.try(
      turn_progress.dispatch(tx, grant.turn_id, id, 0)
      |> result.map_error(Database),
    )
    use <- bool.guard(!fresh, Error(Repeated))
    let base = option.map(approval, fn(one) { one.0 })
    use outcome <- result.try(
      skill_write.run(context, person, write, base) |> result.map_error(Write),
    )
    // The write may have waited for the skill lock. Check the live claim and
    // latest policy before committing; a new requirement for approval rolls
    // back the version, dispatch and receipt together.
    use _ <- result.try(
      sessions.lock_claim(
        tx,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
      |> result.map_error(Claim),
    )
    use #(asks, outside) <- result.try(policy(context, grant.session_id))
    use <- bool.guard(
      approval == None && must_ask(write, asks, outside),
      Error(NeedsApproval),
    )
    use text <- result.try(case outcome {
      skill_write.Unchanged(text) -> Ok(text)
      skill_write.Saved(text, before, after) -> {
        use Nil <- result.map(
          skill_agent_history.record(
            tx,
            person,
            write.name,
            grant.session_id,
            grant.turn_id,
            before,
            after,
            outside,
          )
          |> result.map_error(Database),
        )
        text
      }
    })
    use Nil <- result.try(case approval {
      Some(_) ->
        approvals.store_result(tx, grant.turn_id, id, text)
        |> result.map_error(Approval)
      None -> Ok(Nil)
    })
    use Nil <- result.try(
      skill_change_receipt.finish(tx, grant.turn_id, id, text)
      |> result.map_error(Database),
    )
    use Nil <- result.map(
      turn_progress.returned(tx, grant.turn_id, id, tool, 0)
      |> result.map_error(Database),
    )
    text
  }
  case result {
    Ok(text) -> send_reply.done(text)
    Error(Held(failure)) -> held_call.not_begun(context, call, failure)
    Error(NeedsApproval) -> ask(context, person, write, call)
    Error(Database(_) as failure)
    | Error(Claim(_) as failure)
    | Error(Approval(_) as failure)
    | Error(Write(_) as failure)
    | Error(Unread as failure)
    | Error(Unknown as failure)
    | Error(Repeated as failure) -> failed(failure)
  }
}

fn failed(failure: Failure) -> Response {
  case failure {
    Database(storage.Unavailable) | Write(skill_write.Unavailable) | Unread ->
      reply.problem("try_again", 503)
    Database(storage.Constraint(detail)) | Database(storage.Defect(detail)) ->
      reply.defect("skill change: " <> detail)
    Claim(reason) -> reply.refuse(reason)
    Approval(reason) -> reply.approvals_failed(reason)
    Held(reason) -> held_call.failed(reason)
    Write(skill_write.Refused(reason)) -> reply.problem(reason, 422)
    Repeated -> reused()
    Unknown -> send_reply.unknown()
    NeedsApproval -> reply.problem("try_again", 503)
  }
}
