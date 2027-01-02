//// Slice: reserve a paid model request, send it and settle it once. A temporary
//// refusal may be followed by another send under the next request id. A failed
//// one keeps its maximum counted, unless surely nothing was billed. Each answer is
//// stored before it is settled, so a replay repeats the charge, never the call.
//// An unsettled send too old to be in flight gives way to the next id, and so
//// does one of an earlier owner of the turn that had another input.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import models/complete/billing
import models/complete/retry
import models/complete/series.{type Command, Command}
import models/domain
import models/input
import models/ports
import models/refund

/// A paid answer. `save_failure` says that it could not be kept for a replay.
pub type Completion {
  Completion(
    route: String,
    model: String,
    output: String,
    billing: billing.Billing,
    save_failure: Option(ports.AnswerError),
    /// Codes of the interrupted attempts after which the request was sent
    /// again, in the order of the attempts. `no_answer` is an abandoned one.
    retries: List(String),
  )
}

/// Only `ContextRefused` and `OutcomeUnknown` can follow a final send.
pub type Refusal {
  /// Definitively refused and saved; the reservation keeps its maximum.
  ContextRefused
  AdmissionDenied(code: String)
  RouteNotAllowed
  /// The input is not text messages and tools. Nothing was reserved.
  InvalidInput
  /// The input names an image, and the model sees none.
  ImagesNotAllowed
  /// The input names an image that the turn does not have.
  UnknownImage
  /// The images could not be read; `detail` says why. Nothing was reserved.
  ImagesUnavailable(detail: String)
  BudgetExhausted
  PersonLimitReached
  TeamLimitReached
  KeyLimitReached
  TurnLimitReached
  TurnRequestsExhausted
  RequestIdReused
  AlreadyRequested
  AlreadyReleased
  MeterUnavailable
  MeterRefused(detail: String)
  /// The answers store could not be read; `detail` says why. This call sent
  /// nothing.
  AnswersUnavailable(detail: String)
  /// No complete answer came. The full maximum stays reserved unless surely
  /// nothing was billed. `retries` are the interrupted attempts sent before it.
  OutcomeUnknown(code: String, retries: List(String))
}

/// What stays the same for all attempts of one request.
type Job {
  Job(
    meter: ports.Meter,
    answers: ports.Answers,
    provider: ports.Provider,
    spare_window: Option(fn() -> Bool),
    policy: retry.Policy,
    timer: ports.Timer,
    route: domain.Route,
    command: Command,
    input: input.Checked,
    images: Dict(String, ports.Image),
    maximum_micro: Int,
    digest: String,
    go_on: fn() -> Bool,
  )
}

/// `go_on` is asked after the pause, before every repeated send: the caller may
/// have no use for the answer any more.
pub fn handle(
  meter: ports.Meter,
  answers: ports.Answers,
  provider: ports.Provider,
  policy: retry.Policy,
  timer: ports.Timer,
  allowed_route: domain.Route,
  command: Command,
  go_on go_on: fn() -> Bool,
) -> Result(Completion, Refusal) {
  use <- bool.guard(
    when: command.route != domain.name(allowed_route),
    return: Error(RouteNotAllowed),
  )
  use asked <- result.try(
    input.parse(command.input) |> result.replace_error(InvalidInput),
  )
  let names = input.images(input.content(asked))
  let job =
    Job(
      meter:,
      answers:,
      provider:,
      spare_window: None,
      policy:,
      timer:,
      route: allowed_route,
      command:,
      input: input.with_prefix(asked, domain.prefix_messages(allowed_route)),
      images: dict.new(),
      maximum_micro: domain.maximum_micro(
        allowed_route,
        command.input,
        images: list.length(names),
      ),
      digest: domain.request_digest(allowed_route, command.input),
      go_on:,
    )
  use found <- result.try(
    series.saved_answer(job.policy, answers, command.request_id)
    |> result.map_error(answers_refusal),
  )
  case found {
    Some(#(id, saved)) -> replay(job, id, saved, [])
    None ->
      case command.spare {
        Some(spare) -> with_spare(job, spare, names)
        None -> start(job, names)
      }
  }
}

fn start(job: Job, names: List(String)) -> Result(Completion, Refusal) {
  let Job(command:, route: allowed_route, ..) = job
  // Only here: an answer that is paid and saved needs no images.
  use <- bool.guard(
    when: names != [] && domain.image_tokens(allowed_route) == 0,
    return: Error(ImagesNotAllowed),
  )
  use images <- result.try(
    list.try_map(names, fn(name) {
      command.image(name) |> result.map(fn(image) { #(name, image) })
    })
    |> result.map_error(image_refusal),
  )
  let job = Job(..job, images: dict.from_list(images))
  attempt(job, number: 1, sends: 1, started_ms: None, retries: [])
}

fn with_spare(
  job: Job,
  spare: series.Spare,
  names: List(String),
) -> Result(Completion, Refusal) {
  let id = series.spare_id(job.command.request_id)
  use saved <- result.try(
    job.answers.find(id) |> result.map_error(answers_refusal),
  )
  case saved {
    Some(answer) ->
      replay(switched(job, spare, list.length(names)), id, answer, [])
    None if spare.reserved -> Error(AlreadyRequested)
    None -> start(job, names)
  }
}

fn switched(job: Job, spare: series.Spare, images: Int) -> Job {
  let command = job.command
  let route = domain.scoped(spare.route, command.route <> ":" <> job.digest, 0)
  Job(
    ..job,
    route:,
    provider: spare.provider,
    policy: spare.policy,
    command: series.switch(command, spare),
    maximum_micro: domain.maximum_micro(route, command.input, images:),
    digest: domain.request_digest(route, command.input),
  )
}

fn replay(
  job: Job,
  request_id: String,
  saved: ports.SavedAnswer,
  retries: List(String),
) -> Result(Completion, Refusal) {
  use _ <- result.try(
    series.check_answer(job.meter, reservation(job, request_id), saved)
    |> result.map_error(meter_refusal),
  )
  use <- bool.guard(series.overflow_bytes(saved) != None, Error(ContextRefused))
  let answer =
    domain.Answer(
      model: saved.model,
      output: saved.output,
      input_tokens: saved.input_tokens,
      output_tokens: saved.output_tokens,
      cache: saved.cache,
    )
  Ok(finish(job, request_id, answer, None, retries))
}

fn reservation(job: Job, id: String) -> ports.Reserve {
  let Job(command:, route:, digest:, maximum_micro:, ..) = job
  series.reservation(command, id, route, digest, maximum_micro)
}

/// One send with its own request id, reservation, answer and settlement.
/// `number` picks the id; `sends` counts the sends of this call, which the
/// policy limits. The pause and the window count from `started_ms`, the first.
fn attempt(
  job: Job,
  number number: Int,
  sends sends: Int,
  started_ms started_ms: Option(Int),
  retries retries: List(String),
) -> Result(Completion, Refusal) {
  let Job(meter:, answers:, timer:, route:, command:, digest:, ..) = job
  let request_id = series.attempt_id(command.request_id, number)
  use permission <- result.try(
    reservation(job, request_id)
    |> series.admit(meter, _, job.policy, job.spare_window)
    |> result.map_error(meter_refusal),
  )
  use <- bool.guard(
    option.is_some(job.spare_window)
      && permission != series.Send
      || permission == series.Abandoned
      && retry.only_refusals(job.policy),
    Error(AlreadyRequested),
  )
  let pass_on = fn(reason, refusal) {
    use <- bool.guard(when: !job.go_on(), return: Error(refusal))
    let number = number + 1
    let retries = list.append(retries, [reason])
    let next_id = series.attempt_id(command.request_id, number)
    use found <- result.try(
      answers.find(next_id) |> result.map_error(answers_refusal),
    )
    case found {
      Some(saved) -> replay(job, next_id, saved, retries)
      None -> attempt(primary_only(job), number:, sends:, started_ms:, retries:)
    }
  }
  use <- bool.lazy_guard(when: permission != series.Send, return: fn() {
    case permission {
      series.Released -> pass_on("released", AlreadyReleased)
      series.Superseded -> pass_on("superseded", AlreadyRequested)
      series.Abandoned | series.Send -> pass_on("no_answer", AlreadyRequested)
    }
  })
  let started_ms = option.lazy_unwrap(started_ms, timer.now_ms)
  // A commit can itself block. Once the mark committed we cannot safely
  // release it; keep the hold but never start a late provider request.
  use _ <- result.try(
    series.check_time(job.spare_window) |> result.map_error(meter_refusal),
  )
  case
    job.provider.send(ports.Request(
      request_id: request_id,
      route: domain.name(route),
      input: job.input,
      images: job.images,
      max_output_tokens: domain.max_output_tokens(route),
      cache_hints: domain.cache_hints(route),
      show: option.map(command.show, fn(show) {
        fn(text) { show(request_id, text) }
      }),
    ))
  {
    Ok(answer) -> {
      let save_failure = case
        series.save(answers, request_id, answer, digest, command.input, route)
      {
        Ok(Nil) -> None
        Error(error) -> Some(error)
      }
      Ok(finish(job, request_id, answer, save_failure, retries))
    }
    Error(ports.Interrupted(domain.ContextOverflow)) -> {
      let receipt = series.overflow(digest, command.input)
      case answers.save(request_id, receipt) {
        Ok(Nil) -> Error(ContextRefused)
        Error(_) -> Error(OutcomeUnknown("refusal_not_saved", retries))
      }
    }
    Error(ports.Interrupted(failure: failure)) -> {
      refund.after(meter, request_id, failure)
      let code = domain.failure_code(failure)
      let elapsed_ms = timer.now_ms() - started_ms
      let unknown = Error(OutcomeUnknown(code: code, retries: retries))
      use <- bool.guard(option.is_some(job.spare_window), unknown)
      case retry.decide(job.policy, sends, elapsed_ms, failure) {
        retry.Stop -> {
          use spare <- result.try(option.to_result(
            command.spare,
            OutcomeUnknown(code, retries),
          ))
          let images = dict.size(job.images)
          let in_time = fn() {
            retry.fits(job.policy, spare.policy, timer.now_ms() - started_ms)
          }
          use <- bool.guard(
            !retry.exhausted(job.policy, sends, failure)
              || domain.name(spare.route) == command.route
              || !series.fits(spare, command.input, images)
              || !job.go_on()
              || !in_time(),
            unknown,
          )
          attempt(
            Job(..switched(job, spare, images), spare_window: Some(in_time)),
            1,
            1,
            Some(started_ms),
            list.append(retries, [code]),
          )
        }
        retry.Repeat(after_ms:) -> {
          timer.sleep(after_ms)
          use <- bool.guard(when: !job.go_on(), return: unknown)
          let next = case retry.explicit(failure) {
            True -> job
            False -> primary_only(job)
          }
          attempt(
            next,
            number: number + 1,
            sends: sends + 1,
            started_ms: Some(started_ms),
            retries: list.append(retries, [code]),
          )
        }
      }
    }
  }
}

fn primary_only(job: Job) -> Job {
  Job(..job, command: Command(..job.command, spare: None))
}

fn finish(
  job: Job,
  request_id: String,
  answer: domain.Answer,
  save_failure: Option(ports.AnswerError),
  retries: List(String),
) -> Completion {
  let Job(meter:, timer:, route:, maximum_micro:, ..) = job
  let billing =
    billing.settle(meter, timer, route, request_id, answer, maximum_micro)
  Completion(
    route: domain.name(route),
    model: answer.model,
    output: answer.output,
    billing:,
    save_failure:,
    retries:,
  )
}

fn answers_refusal(error: ports.AnswerError) -> Refusal {
  case error {
    ports.AnswersUnavailable -> AnswersUnavailable(detail: "store unreachable")
    ports.AnswersFailed(detail:) -> AnswersUnavailable(detail:)
  }
}

fn image_refusal(error: ports.ImageError) -> Refusal {
  case error {
    ports.UnknownImage -> UnknownImage
    ports.ImagesUnavailable(detail:) -> ImagesUnavailable(detail:)
  }
}

pub fn meter_refusal(error: ports.MeterError) -> Refusal {
  case error {
    ports.AdmissionDenied(code) -> AdmissionDenied(code)
    ports.BudgetExhausted -> BudgetExhausted
    ports.PersonLimitReached -> PersonLimitReached
    ports.TeamLimitReached -> TeamLimitReached
    ports.KeyLimitReached -> KeyLimitReached
    ports.TurnLimitReached -> TurnLimitReached
    ports.TurnRequestsExhausted -> TurnRequestsExhausted
    ports.RequestIdReused | ports.Superseded -> RequestIdReused
    ports.AlreadyRequested | ports.AlreadySettled -> AlreadyRequested
    ports.AlreadyReleased -> AlreadyReleased
    ports.MeterUnavailable -> MeterUnavailable
    ports.MeterRefused(detail:) -> MeterRefused(detail: detail)
  }
}
