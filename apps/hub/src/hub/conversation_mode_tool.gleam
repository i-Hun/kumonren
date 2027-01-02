//// The tool `conversation_mode` of a turn: the words of a person in the chat
//// become the mode of the conversation. The agent may ask more on its
//// own; it decides more only on fresh words of the person in a conversation that
//// nothing from outside reached, or on their yes.

import approvals
import autonomy_store
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/autonomy_api
import hub/context.{type Context}
import hub/conversation_rule
import hub/conversation_words.{type Wanted, Wanted}
import hub/file_api
import hub/held_call.{type Call}
import hub/memory_consent
import hub/outside
import hub/person_calls
import hub/reply
import hub/send_record
import hub/send_reply
import hub/turn_access
import person_autonomy.{AskAboutAll, Chosen, Conversation, Limited}
import session_activity
import sessions
import storage
import wisp.{type Response}

pub const tool = memory_consent.mode_tool

const shape_text =
  "not recorded: the arguments must be {\"mode\": \"ask\"|\"limited\"|\"full\"|\"yolo\", \"quote\": string}"

const recorded_text =
  "recorded: it holds in this conversation and for the cards created from it, within what the installation allows"

const unquoted_text =
  "not recorded: without words of your person in this turn; to ask more on your own, choose ask"

const card_text =
  "not recorded: this conversation works on a card and follows the conversation that created it; here you can only choose ask"

/// Where `schedule` is offered: the own agent of a person, in a conversation
/// that no key of a program pays.
pub fn offered(schedule: List(String)) -> List(String) {
  case schedule {
    [] -> []
    _ -> [tool]
  }
}

pub fn run(context: Context, call: Call) -> Response {
  use right <- turn_access.require_claim(context, call.grant)
  let wanted = {
    use mode <- decode.field("mode", decode.string)
    use quote <- decode.field("quote", decode.string)
    decode.success(#(mode, quote))
  }
  let asked = fn(mode, quote) {
    record(
      context,
      call,
      Wanted(
        right.person,
        call.grant.session_id,
        call.grant.turn_id,
        mode,
        quote,
      ),
    )
  }
  case json.parse(call.arguments, wanted) {
    // An older engine still says this.
    Ok(#("normal", quote)) -> asked(Chosen(Limited), quote)
    Ok(#(word, quote)) ->
      case conversation_rule.mode(word) {
        Ok(mode) -> asked(mode, quote)
        Error(conversation_rule.Unread) -> send_reply.done(shape_text)
      }
    Error(_) -> send_reply.done(shape_text)
  }
}

fn record(context: Context, call: Call, wanted: Wanted) -> Response {
  use governed <- person_calls.governed(context, wanted.session_id)
  case governed {
    person_calls.ByLevel(..) | person_calls.ByProgram(..) ->
      send_reply.done("not recorded: this conversation takes no mode")
    person_calls.ByPerson(card: Some(_), ..) if wanted.mode != AskAboutAll ->
      send_reply.done(card_text)
    person_calls.ByPerson(resolved:, ..) -> {
      // A person who was asked decides, whatever holds by now.
      use asked <- held_call.asked(context, call)
      case asked {
        Some(_) -> confirm(context, call, wanted)
        None -> decide(context, call, wanted, resolved)
      }
    }
  }
}

/// Asking more needs nothing. Deciding more goes without a question only on
/// words that are fresh, in a conversation that nothing from outside reached.
fn decide(
  context: Context,
  call: Call,
  wanted: Wanted,
  resolved: person_autonomy.Resolved,
) -> Response {
  use found <- stored(conversation_words.said(context, wanted))
  use settings <- stored(autonomy_store.settings(
    context.database,
    person: wanted.person,
  ))
  let next =
    person_autonomy.resolve(
      autonomy_api.level(context),
      settings,
      Some(wanted.mode),
    )
  let words = conversation_words.quoted(found.message, wanted.quote)
  let value = Conversation(wanted.mode, words)
  let holds =
    option.map(found.stored, fn(one) { one.mode }) == Some(wanted.mode)
  let narrows =
    wanted.mode == Chosen(Limited)
    && !person_autonomy.stricter(resolved, than: next)
  case wanted.mode, holds, narrows {
    AskAboutAll, _, _ ->
      store(
        context,
        call,
        wanted,
        value,
        found.message,
        conversation_words.Unchecked,
      )
    // Also a repeat of a call whose answer was lost.
    Chosen(_), True, _ -> send_reply.done(recorded_text)
    // Stored without the words, it would override what the person sets later.
    Chosen(_), False, True ->
      case words {
        Some(_) ->
          store(
            context,
            call,
            wanted,
            value,
            found.message,
            conversation_words.Unchecked,
          )
        None -> send_reply.done(unquoted_text)
      }
    Chosen(_), False, False -> {
      use outside <- outside_of(context, wanted.session_id)
      case words, found.message {
        Some(_), Some(message) ->
          case
            !outside
            && !message.automated_input
            && conversation_words.fresh(message, found.changes)
          {
            True ->
              store(
                context,
                call,
                wanted,
                value,
                found.message,
                conversation_words.Fresh,
              )
            False -> confirm(context, call, wanted)
          }
        _, _ -> confirm(context, call, wanted)
      }
    }
  }
}

/// Tool results, events and attached files.
fn outside_of(
  context: Context,
  session_id: String,
  next: fn(Bool) -> Response,
) -> Response {
  let files = fn(entries: List(sessions.Entry)) {
    list.any(entries, fn(entry) { file_api.has_files(entry.text) })
  }
  case
    outside.reached(context, session_id),
    sessions.read_session(context.turns, session_id:)
  {
    Ok(reached), Ok(entries) -> next(reached || files(entries))
    Error(unread), _ -> {
      wisp.log_warning("conversation_mode: " <> outside.detail(unread))
      reply.problem("try_again", 503)
    }
    Ok(_), Error(refusal) -> reply.refuse(refusal)
  }
}

fn stored(
  read: Result(value, storage.Failure),
  next: fn(value) -> Response,
) -> Response {
  case read {
    Ok(value) -> next(value)
    Error(storage.Unavailable)
    | Error(storage.Constraint(_))
    | Error(storage.Defect(_)) -> reply.problem("try_again", 503)
  }
}

/// The person sees the mode and the quote, and it applies on their yes.
fn confirm(context: Context, call: Call, wanted: Wanted) -> Response {
  use Nil <- asked_of_the_person(context, call, wanted.person)
  use allowed <- held_call.run(
    context,
    call,
    view: held_call.view(call.arguments),
  )
  case held_call.begin(context, call, allowed) {
    Error(failure) -> held_call.not_begun(context, call, failure)
    Ok(Nil) -> {
      let outcome = {
        use found <- result.try(
          conversation_words.said(context, wanted)
          |> result.map_error(autonomy_store.NotStored),
        )
        let value =
          Conversation(
            wanted.mode,
            conversation_words.quoted(found.message, wanted.quote),
          )
        conversation_words.written(
          context,
          wanted,
          value,
          found.message,
          conversation_words.Unchecked,
        )
      }
      held_call.finish(context, call, allowed, case outcome {
        Ok(Nil) -> Some(recorded_text)
        Error(refusal) -> {
          wisp.log_error("conversation_mode: " <> string.inspect(refusal))
          None
        }
      })
    }
  }
}

/// Puts the question to the person of the conversation alone, before
/// `held_call` would follow the rules of tools and their automatic approver.
/// `held_call` then finds this question.
fn asked_of_the_person(
  context: Context,
  call: Call,
  person: String,
  next: fn(Nil) -> Response,
) -> Response {
  let id = send_record.request_id(call.grant.turn_id, call.id)
  let requested = {
    use found <- result.try(approvals.find_question(context.database, id))
    case found, held_call.view(call.arguments) {
      None, held_call.ShowsAll ->
        approvals.request(
          approvals.postgres(context.database),
          mode: approvals.AlwaysAsk,
          request_id: id,
          turn_id: call.grant.turn_id,
          tool: call.tool,
          arguments: call.arguments,
          approvers: [person],
          ttl_seconds: context.approval_seconds,
        )
        |> result.replace(Nil)
      None, held_call.HidesPart
      | Some(_), held_call.HidesPart
      | Some(_), held_call.ShowsAll
      -> Ok(Nil)
    }
  }
  case requested {
    Ok(Nil) -> next(Nil)
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
  }
}

fn store(
  context: Context,
  call: Call,
  wanted: Wanted,
  value: person_autonomy.Conversation,
  message: Option(session_activity.PersonMessage),
  check: conversation_words.Check,
) -> Response {
  case conversation_words.written(context, wanted, value, message, check) {
    Ok(Nil) -> send_reply.done(recorded_text)
    Error(autonomy_store.NotStored(_)) -> reply.problem("try_again", 503)
    // The person changed it in the web meanwhile.
    Error(autonomy_store.Locked) -> confirm(context, call, wanted)
    Error(autonomy_store.InvalidTool as refusal)
    | Error(autonomy_store.TooManyTools as refusal)
    | Error(autonomy_store.QuoteTooLong as refusal)
    | Error(autonomy_store.NotText as refusal) -> {
      wisp.log_warning("conversation_mode: " <> string.inspect(refusal))
      send_reply.done("not recorded")
    }
  }
}
