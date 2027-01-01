//// What the slices with one price per answer share: reserve, send once, settle
//// or refund.
//// The price is known before anything is sent. A repeat of a request that was
//// sent is refused, never sent again.

import gleam/option.{type Option, None, Some}
import gleam/result
import models/domain
import models/ports
import models/refund

/// A request, who pays for it and what all requests of the turn may cost.
pub type Command {
  Command(
    request_id: String,
    turn_id: String,
    account: String,
    period: String,
    turn_limit_micro: Int,
    turn_request_limit: Int,
  )
}

/// With `unsettled` the price is not recorded and stays held.
pub type Paid(answer) {
  Paid(answer: answer, unsettled: Option(ports.MeterError))
}

pub type Refusal {
  /// It cannot be sent, so nothing was paid.
  Unsendable
  /// Nothing was sent.
  Unpaid(ports.MeterError)
  /// The server surely billed nothing, so the price went back.
  Unbilled(code: String)
  /// It may have been paid; the price stays counted.
  NoAnswer(code: String)
}

/// `send` sends once and checks the answer. What nobody can use is `Lost`: what it
/// cost is not known, so the price stays held.
pub fn once(
  meter: ports.Meter,
  command: Command,
  model model: String,
  price_version price_version: String,
  price price: Int,
  digest digest: String,
  send send: fn() -> Result(answer, domain.Failure),
) -> Result(Paid(answer), Refusal) {
  let Command(request_id:, ..) = command
  use _ <- result.try(
    meter.reserve(ports.Reserve(
      request_id:,
      turn_id: command.turn_id,
      account: command.account,
      period: command.period,
      route: model,
      request_digest: digest,
      price_version:,
      maximum_micro: price,
      turn_limit_micro: command.turn_limit_micro,
      turn_request_limit: command.turn_request_limit,
    ))
    |> result.try(fn(_) { meter.mark_sent(request_id, None) })
    |> result.map_error(Unpaid),
  )
  use answer <- result.map(
    send()
    |> result.map_error(fn(failure) {
      refund.after(meter, request_id, failure)
      let code = domain.failure_code(failure)
      case refund.is_unbilled(failure) {
        True -> Unbilled(code)
        False -> NoAnswer(code)
      }
    }),
  )
  // The journal counts tokens, so one answer stands for one input token.
  let used =
    ports.Usage(
      model_actual: model,
      input_tokens: 1,
      output_tokens: 0,
      cache: domain.cache(1, read_tokens: 0, write_tokens: 0),
      cost_micro: price,
    )
  let unsettled = case meter.settle(request_id, used) {
    Ok(Nil) -> None
    Error(error) -> Some(error)
  }
  Paid(answer:, unsettled:)
}

/// For the `send` of `once`.
pub fn failure(interrupted: ports.Interrupted) -> domain.Failure {
  interrupted.failure
}
