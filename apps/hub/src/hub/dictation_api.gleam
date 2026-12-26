//// Dictation in the public API: a recording of a person becomes text, which
//// they send themselves. The recording and the text are not kept (ADR-0090).

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/claimed_meter
import hub/context.{type Context}
import hub/record
import hub/reply
import models
import people.{type Person}
import pog
import storage
import wisp.{type Request, type Response}

/// The body is a WAV file. Every request is paid anew.
pub fn transcribe(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use transcriber <- configured(context.media.transcriber)
  let request = wisp.set_max_body_size(request, models.recording_byte_limit)
  use recording <- wisp.require_bit_array_body(request)
  // A turn of its own for the money: the journal counts by turns.
  let id =
    "dictation-"
    <> string.lowercase(bit_array.base16_encode(crypto.strong_random_bytes(16)))
  let heard =
    models.transcribe(
      meter(context, person, id),
      transcriber,
      request_id: id,
      turn_id: id,
      account: context.account,
      period: context.period,
      recording:,
    )
  case heard {
    Ok(models.Transcript(text:, billing:)) -> {
      case billing {
        models.Charged(_) -> Nil
        models.Held(reason:, ..) ->
          wisp.log_error("dictation not settled: " <> string.inspect(reason))
      }
      reply.ok([#("text", json.string(text))], 200)
    }
    Error(reason) -> refused(reason)
  }
}

fn configured(
  transcriber: Option(models.Transcriber),
  next: fn(models.Transcriber) -> Response,
) -> Response {
  case transcriber {
    Some(transcriber) -> next(transcriber)
    None -> reply.problem("no_dictation", 409)
  }
}

/// Counts for the person and their teams, like a request of a turn.
fn meter(context: Context, person: Person, id: String) -> models.Meter {
  models.guarded_meter(
    context.db,
    // A recording belongs to no turn, so nothing can stop it.
    fn(_) { Ok(Nil) },
    claimed_meter.accounts_of(_, person.id),
    admitted(_, person, id),
    fn(reason) {
      let facts = [#("reason", audit.Code(reason))]
      record.keep(context, entry(person, id, audit.Denied, facts))
    },
    fn(reason) {
      wisp.log_warning(
        "hold of dictation " <> id <> " not returned: " <> reason,
      )
    },
  )
}

/// In the transaction that admits the request.
fn admitted(
  tx: pog.Connection,
  person: Person,
  id: String,
) -> Result(Nil, models.MeterError) {
  audit.record_action(tx, entry(person, id, audit.Allowed, []))
  |> result.map_error(fn(failure) {
    case failure {
      storage.Unavailable -> models.meter_unavailable
      storage.Constraint(_) | storage.Defect(_) ->
        models.meter_refused(string.inspect(failure))
    }
  })
}

fn entry(
  person: Person,
  id: String,
  outcome: audit.Outcome,
  facts: List(#(String, audit.Fact)),
) -> audit.Action {
  let action =
    record.action(
      audit.Person(person.id),
      None,
      "dictation.request",
      "person/" <> person.id,
      outcome,
    )
  audit.Action(
    ..action,
    facts: dict.from_list([#("request_id", audit.Code(id)), ..facts]),
  )
}

fn refused(reason: models.NotTranscribed) -> Response {
  case reason {
    models.NotARecording -> reply.problem("invalid_recording", 422)
    models.RecordingTooLong -> wisp.content_too_large()
    models.NoTranscript(code:) -> {
      wisp.log_warning("no transcript: " <> code)
      reply.problem("transcription_failed", 502)
    }
    models.NotPaid(refusal) ->
      case refusal {
        models.BudgetExhausted
        | models.PersonLimitReached
        | models.TeamLimitReached
        | models.KeyLimitReached -> reply.problem("limit_reached", 409)
        models.MeterUnavailable -> reply.problem("try_again", 503)
        models.AdmissionDenied(_)
        | models.RouteNotAllowed
        | models.InvalidInput
        | models.ImagesNotAllowed
        | models.UnknownImage
        | models.ImagesUnavailable(_)
        | models.TurnLimitReached
        | models.TurnRequestsExhausted
        | models.RequestIdReused
        | models.AlreadyRequested
        | models.AlreadyReleased
        | models.MeterRefused(_)
        | models.AnswersUnavailable(_)
        | models.OutcomeUnknown(..) ->
          reply.defect("dictation: " <> string.inspect(refusal))
      }
  }
}
