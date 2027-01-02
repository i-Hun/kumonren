//// The request ids of one series of sends, and whether a send may go out now.
//// Pure: it only asks the ports.

import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import models/complete/retry
import models/complete/turn_recovery
import models/domain
import models/ports

/// One additional route, selected by the hub, never by the caller's input.
pub type Spare {
  Spare(
    route: domain.Route,
    provider: ports.Provider,
    policy: retry.Policy,
    input_tokens: Int,
    turn_limit_micro: Int,
    turn_request_limit: Int,
    reserved: Bool,
  )
}

/// The input and the limits authorized by the hub, not the provider.
pub type Command {
  Command(
    request_id: String,
    turn_id: String,
    account: String,
    period: String,
    route: String,
    spare: Option(Spare),
    input: String,
    recovery: Option(turn_recovery.Recovery),
    image: fn(String) -> Result(ports.Image, ports.ImageError),
    turn_limit_micro: Int,
    turn_request_limit: Int,
    show: Option(fn(String, String) -> Result(Nil, ports.NotShown)),
  )
}

pub fn switch(command: Command, spare: Spare) -> Command {
  Command(
    ..command,
    request_id: spare_id(command.request_id),
    route: domain.name(spare.route),
    spare: None,
    turn_limit_micro: int.min(command.turn_limit_micro, spare.turn_limit_micro),
    turn_request_limit: int.min(
      command.turn_request_limit,
      spare.turn_request_limit,
    ),
  )
}

pub fn reservation(
  command: Command,
  id: String,
  route: domain.Route,
  digest: String,
  maximum: Int,
) -> ports.Reserve {
  ports.Reserve(
    request_id: id,
    turn_id: command.turn_id,
    account: command.account,
    period: command.period,
    route: domain.name(route),
    request_digest: digest,
    price_version: domain.price_version(route),
    maximum_micro: maximum,
    turn_limit_micro: command.turn_limit_micro,
    turn_request_limit: command.turn_request_limit,
  )
}

pub fn prepare(
  meter: ports.Meter,
  command: Command,
  request: ports.Reserve,
  route: domain.Route,
  policy: retry.Policy,
  in_time: Option(fn() -> Bool),
  go_on: fn() -> Bool,
) -> Result(Permission, ports.MeterError) {
  case meter.reserve(request) {
    Ok(Nil) -> {
      // A young send of a projected input may have a saved later attempt.
      let permitted = permit(meter, policy, request.request_id, in_time)
      let sent = permitted == Error(ports.AlreadyRequested)
      case sent && turn_recovery.projected(command.recovery) {
        True -> Ok(ReplayOnly)
        False -> permitted
      }
    }
    Error(ports.Superseded as refusal)
    | Error(ports.RequestIdReused as refusal)
    | Error(ports.BudgetExhausted as refusal) -> {
      let recovered =
        turn_recovery.recover(
          command.recovery,
          route,
          meter,
          request,
          spare_id(request.request_id),
          go_on,
          refusal,
        )
      use <- bool.guard(recovered == Error(ports.Superseded), Ok(Superseded))
      use decision <- result.map(recovered)
      case decision {
        turn_recovery.Released -> Released
        turn_recovery.ReplayOnly -> ReplayOnly
      }
    }
    Error(ports.AdmissionDenied(_) as refusal)
    | Error(ports.PersonLimitReached as refusal)
    | Error(ports.TeamLimitReached as refusal)
    | Error(ports.KeyLimitReached as refusal)
    | Error(ports.TurnLimitReached as refusal)
    | Error(ports.TurnRequestsExhausted as refusal)
    | Error(ports.AlreadyRequested as refusal)
    | Error(ports.AlreadySettled as refusal)
    | Error(ports.AlreadyReleased as refusal)
    | Error(ports.MeterUnavailable as refusal)
    | Error(ports.MeterRefused(_) as refusal) -> Error(refusal)
  }
}

pub fn load_images(
  names: List(String),
  read: fn(String) -> Result(ports.Image, ports.ImageError),
) -> Result(dict.Dict(String, ports.Image), ports.ImageError) {
  list.try_map(names, fn(name) {
    read(name) |> result.map(fn(image) { #(name, image) })
  })
  |> result.map(dict.from_list)
}

pub fn spare_id(id: String) -> String {
  id <> "/spare"
}

/// The id of the backup at `position` of a chain; the first is the spare's.
pub fn route_id(id: String, position: Int) -> String {
  case position {
    1 -> spare_id(id)
    _ -> spare_id(id) <> "-" <> int.to_string(position)
  }
}

pub fn fits(spare: Spare, input: String, images: Int) -> Bool {
  let tokens = domain.image_tokens(spare.route)
  { images == 0 || tokens > 0 }
  && domain.maximum_input(spare.route, input, images) <= spare.input_tokens
}

pub fn save(
  answers: ports.Answers,
  request_id: String,
  answer: domain.Answer,
  digest: String,
  input: String,
  route: domain.Route,
) -> Option(ports.AnswerError) {
  let saved =
    answers.save(
      request_id,
      ports.SavedAnswer(
        input_digest: digest,
        model: answer.model,
        output: answer.output,
        input_tokens: answer.input_tokens,
        output_tokens: answer.output_tokens,
        cache: answer.cache,
        input_bytes: bit_array.byte_size(bit_array.from_string(input)),
        route: domain.name(route),
      ),
    )
  case saved {
    Ok(Nil) -> None
    Error(error) -> Some(error)
  }
}

/// Replay a saved answer or resume at the last reservation, never an older one.
pub type Lookup {
  Saved(id: String, answer: ports.SavedAnswer)
  SpareUnavailable
  Missing(number: Int)
}

pub fn saved_answer(
  policy: retry.Policy,
  answers: ports.Answers,
  command: Command,
  replay: ports.Replay,
) -> Result(Lookup, ports.AnswerError) {
  let base = command.request_id
  case replay {
    ports.InOrder -> {
      let ids = case retry.only_refusals(policy) {
        True -> list.map(numbers, attempt_id(base, _))
        False -> [base]
      }
      first_saved(answers, ids, Missing(1))
    }
    ports.LastSaved(reserved) -> {
      let spare = spare_id(base)
      let ids = list.map(numbers, attempt_id(base, _))
      use found <- result.try(reserved([spare, ..ids]))
      use answer <- result.map(last_saved(answers, ids, found))
      let blocked = command.spare == None && list.contains(found, spare)
      case answer {
        Missing(_) if blocked -> SpareUnavailable
        Missing(_) | Saved(..) | SpareUnavailable -> answer
      }
    }
  }
}

pub fn later_answer(
  answers: ports.Answers,
  base: String,
  after: String,
  replay: ports.Replay,
) -> Result(Lookup, ports.AnswerError) {
  let ids = list.map(numbers, attempt_id(base, _))
  let later = list.drop_while(ids, fn(id) { id != after }) |> list.drop(1)
  case replay {
    ports.InOrder -> first_saved(answers, later, Missing(1))
    ports.LastSaved(reserved) -> {
      use found <- result.try(reserved(later))
      last_saved(answers, later, found)
    }
  }
}

fn last_saved(
  answers: ports.Answers,
  ids: List(String),
  reserved: List(String),
) -> Result(Lookup, ports.AnswerError) {
  // `ids` is a suffix ending at last_number. Keep released ids for prepare.
  let offset = last_number - list.length(ids)
  let #(number, kept) =
    list.index_fold(ids, #(1, []), fn(acc, id, index) {
      use <- bool.guard(!list.contains(reserved, id), acc)
      #(offset + index + 1, [id, ..acc.1])
    })
  first_saved(answers, kept, Missing(number))
}

fn first_saved(
  answers: ports.Answers,
  ids: List(String),
  missing: Lookup,
) -> Result(Lookup, ports.AnswerError) {
  use found, id <- list.try_fold(ids, missing)
  use <- bool.guard(found != missing, Ok(found))
  use answer <- result.map(answers.find(id))
  option.map(answer, Saved(id, _)) |> option.unwrap(missing)
}

pub fn answer_of(saved: ports.SavedAnswer) -> domain.Answer {
  domain.Answer(
    model: saved.model,
    output: saved.output,
    input_tokens: saved.input_tokens,
    output_tokens: saved.output_tokens,
    cache: saved.cache,
  )
}

/// What to do with a reserved request.
pub type Permission {
  Send
  /// Sent too long ago to be in flight still, and without a saved answer.
  Abandoned
  /// Its money returned, because it was not sent or the provider refused it.
  /// There is no answer under the id.
  Released
  /// Held for a sent projected input. Nothing is sent: only a saved later
  /// attempt may answer.
  ReplayOnly
  /// An earlier owner of the turn sent another input. Its money stays held.
  Superseded
}

pub fn check_time(
  in_time: Option(fn() -> Bool),
) -> Result(Nil, ports.MeterError) {
  case in_time {
    None -> Ok(Nil)
    Some(fits) ->
      case fits() {
        True -> Ok(Nil)
        False -> Error(ports.AdmissionDenied("model_window_expired"))
      }
  }
}

/// Only an unsettled send can be abandoned. A young send may still answer.
fn permit(
  meter: ports.Meter,
  policy: retry.Policy,
  request_id: String,
  in_time: Option(fn() -> Bool),
) -> Result(Permission, ports.MeterError) {
  case meter.mark_sent(request_id, in_time) {
    Ok(Nil) -> Ok(Send)
    Error(error) ->
      case error {
        ports.AlreadyReleased -> Ok(Released)
        ports.AlreadyRequested -> {
          use age_ms <- result.try(meter.sent_age_ms(request_id))
          case age_ms > retry.abandoned_after_ms(policy) {
            True -> Ok(Abandoned)
            False -> Error(error)
          }
        }
        ports.AdmissionDenied(..)
        | ports.BudgetExhausted
        | ports.PersonLimitReached
        | ports.TeamLimitReached
        | ports.KeyLimitReached
        | ports.TurnLimitReached
        | ports.TurnRequestsExhausted
        | ports.RequestIdReused
        | ports.Superseded
        | ports.AlreadySettled
        | ports.MeterUnavailable
        | ports.MeterRefused(..) -> Error(error)
      }
  }
}

/// A parked turn resumes up to 8 times, and each resume may add sends.
pub const last_number = 32

pub const numbers = [
  1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22,
  23, 24, 25, 26, 27, 28, 29, 30, 31, last_number,
]

/// One lookup covers the original input, its three smaller replacements,
/// and the ordinary sends of each.
pub fn attempt_ids(request_id: String) -> List(String) {
  use suffix <- list.flat_map(["", "/compact-1", "/compact-2", "/compact-3"])
  let id = request_id <> suffix
  list.append(
    list.map(numbers, route_id(id, _)),
    list.map(numbers, attempt_id(id, _)),
  )
}

/// The first attempt keeps the caller's id. Later attempts add their number.
pub fn attempt_id(request_id: String, number: Int) -> String {
  case number {
    1 -> request_id
    _ -> request_id <> "/" <> int.to_string(number)
  }
}

/// A normal output contains content and tool calls, never this envelope.
const overflow_output = "{\"error\":\"context_overflow\"}"

pub fn overflow_bytes(saved: ports.SavedAnswer) -> Option(Int) {
  case
    saved.route == ""
    && saved.model == ""
    && saved.output == overflow_output
    && saved.input_tokens == 0
    && saved.output_tokens == 0
    && saved.cache == domain.no_cache
    && saved.input_bytes > 0
  {
    True -> Some(saved.input_bytes)
    False -> None
  }
}

pub fn overflow(digest: String, input: String) -> ports.SavedAnswer {
  ports.SavedAnswer(
    input_digest: digest,
    model: "",
    output: overflow_output,
    input_tokens: 0,
    output_tokens: 0,
    cache: domain.no_cache,
    input_bytes: bit_array.byte_size(bit_array.from_string(input)),
    route: "",
  )
}
