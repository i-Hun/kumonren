//// Which calls of the browser wait for the person, in the same way as a message
//// in their name. Their yes holds for the card that they saw.

import approvals
import browser
import gleam/bool
import gleam/option.{type Option, None, Some}
import hub/autonomy
import hub/call_review
import hub/context.{type Context}
import hub/held_call.{type Call, Call}
import hub/named_approvers
import hub/person_calls
import hub/reply
import hub/send_record
import hub/send_reply
import wisp.{type Response}

/// Gives what became of a call and how to answer it.
pub type Act =
  fn(browser.Input) -> #(browser.Output, fn() -> Response)

/// The card that the person was asked about, if they were. A call that was
/// sent before gets its result here.
pub fn asked(
  context: Context,
  call: Call,
  next: fn(Option(String)) -> Response,
) -> Response {
  let id = send_record.request_id(call.grant.turn_id, call.id)
  case approvals.find_question(context.database, id) {
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
    Ok(None) -> next(None)
    Ok(Some(question)) -> {
      let input = input(call, call.arguments)
      case
        question.tool == call.tool,
        browser.approved(input, question.arguments)
      {
        True, Ok(_) -> {
          let held = Call(..call, arguments: question.arguments)
          use <- held_call.recorded(context, held)
          next(Some(question.arguments))
        }
        _, _ ->
          held_call.refuse(
            context,
            call,
            "reused_call_id",
            held_call.reused_text,
          )
      }
    }
  }
}

fn input(call: Call, arguments: String) -> browser.Input {
  browser.input(
    tool: call.tool,
    arguments:,
    conversation: call.grant.session_id,
  )
}

/// Acts at once, or once after the yes of the person.
pub fn run(
  context: Context,
  call: Call,
  card: Option(String),
  ports: browser.Ports,
  input: browser.Input,
  act: Act,
) -> Response {
  case card {
    Some(card) -> held(context, call, card, input, act)
    None -> {
      use asks <- asks(context, call)
      use <- bool.lazy_guard(!asks, fn() { act(input).1() })
      case browser.preview(ports, input) {
        Ok(card) -> held(context, call, card, input, act)
        Error(browser.Unknown) -> send_reply.unknown()
        Error(browser.Done(text))
        | Error(browser.Refused(text))
        | Error(browser.Shown(text, _)) -> send_reply.done(text)
      }
    }
  }
}

fn asks(context: Context, call: Call, next: fn(Bool) -> Response) -> Response {
  case named_approvers.ruled(context, call.tool) {
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
    Ok(ruled) ->
      case person_calls.of(context, call.grant.session_id) {
        Error(person_calls.Unread) -> reply.problem("try_again", 503)
        Ok(governed) ->
          next(waits(context.autonomy, governed, call.tool, ruled:))
      }
  }
}

/// A sign-in cannot be taken back; a click and typing are changes; the other
/// tools read. The level also holds where the settings of a person do not.
pub fn waits(
  level: autonomy.Autonomy,
  governed: person_calls.Governed,
  tool: String,
  ruled ruled: Bool,
) -> Bool {
  let changes = call_review.browser_change(tool)
  ruled
  || autonomy.asks_aspect(level, changes)
  || person_calls.asks(governed, tool, changes)
}

fn held(
  context: Context,
  call: Call,
  card: String,
  input: browser.Input,
  act: Act,
) -> Response {
  case browser.approved(input, card) {
    Error(_) ->
      held_call.refuse(context, call, "reused_call_id", held_call.reused_text)
    Ok(bound) -> {
      let action = Call(..call, arguments: card)
      let view = held_call.view(card)
      use allowed <- held_call.run(context, action, view:)
      case held_call.begin(context, action, allowed) {
        Error(failure) -> held_call.not_begun(context, action, failure)
        Ok(Nil) -> {
          let #(output, answer) = act(bound)
          let finish = held_call.finish(context, action, allowed, _)
          case output {
            browser.Done(text) | browser.Refused(text) -> finish(Some(text))
            browser.Unknown -> finish(None)
            browser.Shown(..) -> {
              // The record keeps no image: a repeat gets these words.
              let _ =
                finish(Some(
                  "the screenshot was shown: call browser_screenshot again",
                ))
              answer()
            }
          }
        }
      }
    }
  }
}
