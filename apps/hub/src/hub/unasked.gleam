//// What the agent did without a question where a stricter level asks. The
//// exact arguments are in the journal of the turn and in the row that the call
//// leaves; the entry in the action log names the turn, the call and the tool.

import audit
import gleam/bool
import gleam/dict
import gleam/option.{Some}
import gleam/result
import hub/autonomy
import hub/context.{type Context}
import hub/held_call.{type Call, Call}
import hub/outside
import hub/person_calls.{type Governed}
import hub/send_record
import person_autonomy.{type Aspect}
import pog

pub type Way {
  AskFirst
  /// `outside`: whether something from outside had reached the conversation.
  AtOnce(outside: Bool)
}

/// How the agent may keep something for later. `settled`: the person is asked
/// in any case. In Limited mode, for a program, and where no settings hold,
/// they are also asked after something from outside.
pub fn way(
  context: Context,
  session_id: String,
  governed: Governed,
  settled settled: Bool,
) -> Result(Way, outside.Unread) {
  use <- bool.guard(settled, Ok(AskFirst))
  use outside <- result.map(outside.reached(context, session_id))
  let careful = case governed {
    person_calls.ByLevel(..) | person_calls.ByProgram(..) -> True
    person_calls.ByPerson(resolved:, ..) -> resolved.careful
  }
  case outside && careful {
    True -> AskFirst
    False -> AtOnce(outside:)
  }
}

pub type NotRecorded {
  NotRecorded
}

/// `record` for a call of a turn.
pub fn record_call(
  context: Context,
  transaction: pog.Connection,
  governed: Governed,
  aspect: Aspect,
  call: Call,
  person person: String,
  outside outside: Bool,
) -> Result(Nil, NotRecorded) {
  let Call(grant:, id:, tool:, ..) = call
  let turn_id = grant.turn_id
  record(
    context,
    transaction,
    governed,
    aspect,
    turn_id:,
    call_id: id,
    tool:,
    person:,
    outside:,
  )
}

/// In the transaction of the action, before it leaves the hub. `outside`:
/// whether something from outside had reached the conversation. `context`: at
/// the level of the conversation, which the settings of a person carry too.
pub fn record(
  context: Context,
  transaction: pog.Connection,
  governed: Governed,
  aspect: Aspect,
  turn_id turn_id: String,
  call_id call_id: String,
  tool tool: String,
  person person: String,
  outside outside: Bool,
) -> Result(Nil, NotRecorded) {
  use Nil <- result.try(
    person_calls.decided_in(transaction, governed, aspect)
    |> result.replace_error(NotRecorded),
  )
  let level = case governed {
    person_calls.ByLevel(..) -> autonomy.ceiling(context.autonomy)
    person_calls.ByPerson(resolved:, ..) | person_calls.ByProgram(resolved:) ->
      person_autonomy.held_to(resolved)
  }
  audit.record_action(
    transaction,
    audit.Action(
      actor: audit.Engine,
      on_behalf_of: Some(person),
      name: "agent.unasked",
      target: send_record.request_id(turn_id, call_id),
      outcome: audit.Allowed,
      facts: dict.from_list([
        #("turn_id", audit.Code(turn_id)),
        #("tool", audit.Code(tool)),
        #("autonomy", audit.Code(person_autonomy.level_word(level))),
        #("aspect", audit.Code(person_autonomy.aspect_id(aspect))),
        #(
          "outside",
          audit.Code(case outside {
            True -> "yes"
            False -> "no"
          }),
        ),
      ]),
    ),
  )
  |> result.replace_error(NotRecorded)
}
