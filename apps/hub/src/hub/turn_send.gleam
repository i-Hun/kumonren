//// Sends one model request of a turn, through its backups when the purpose has
//// them.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/chain_choice
import hub/compaction
import hub/context.{type Context} as hub
import hub/handoff
import hub/image_api
import hub/model_chain
import hub/model_choice
import hub/model_park
import hub/model_retry
import hub/model_setting
import hub/money_wait
import hub/refused_call
import hub/reply
import hub/turn_access
import identity
import model_routes
import models
import sessions
import wisp.{type Response}

/// The failures of a provider after which a wait and another send may work. An
/// answer that took too long (`timeout`) is not among them: it would take as long
/// again, and be paid for again.
const passing = [
  "connect", "connection", "http_408", "http_429", "http_500", "http_502",
  "http_503", "http_504", "http_529",
]

/// The codes that prove another send of this model would fail the same way: the
/// provider refused the request, the key or the model, or the send cannot be
/// made at all.
const lasting = [
  "http_400", "http_401", "http_403", "http_404", "http_413", "http_422", "tls",
  "unknown_image", "streaming_not_supported",
]

pub type Request {
  Request(
    catalogue: Context,
    context: Context,
    provider: models.Provider,
    grant: identity.Grant,
    /// The turn that pays: the lead's for an executor.
    payer: String,
    id: String,
    input: models.TurnInput,
    show: Option(fn(String, String) -> Result(Nil, models.NotShown)),
    route: models.Route,
    /// Empty unless the request writes a summary.
    summary: String,
    purpose: Option(#(String, String, String)),
    /// What the engine is told after a refusal that no repeat can change.
    ended: fn(Response) -> Response,
  )
}

pub fn run(
  request: Request,
  next: fn(models.Completion) -> Response,
) -> Response {
  let Request(
    catalogue:,
    context:,
    provider:,
    grant:,
    payer:,
    id:,
    input:,
    show:,
    route:,
    summary:,
    purpose:,
    ended:,
  ) = request
  // The engine waits longer for these than any other caller of a model.
  let context =
    hub.Context(..context, retry: model_retry.of_turn(context.retry))
  use chain <- chain_choice.chained(context, payer == grant.turn_id, purpose)
  // A wait too long to sit out is noted, and the turn sleeps through it. What
  // the spare leaves behind is noted on its own.
  let #(noted, failures) = model_routes.noted()
  let #(noted_spare, spare_failures) = model_routes.noted()
  let selected = case summary, chain {
    "", None ->
      model_choice.spare(
        watched(context, noted_spare),
        id,
        grant.turn_id,
        payer,
      )
    _, _ -> Ok(None)
  }
  let single = fn() {
    use spare <- result.try(selected)
    let allowed = fn() { turn_access.still_holds(context, grant) }
    let #(provider, spare) = models.before_send(noted(provider), spare, allowed)
    models.complete_turn(
      context.meter(grant, context.answer_route),
      context.answers,
      provider,
      context.retry,
      context.timer,
      route,
      spare:,
      database: context.database,
      request_id: id,
      turn_id: payer,
      account: hub.account,
      period: hub.period,
      route: context.model,
      input:,
      image: image_api.of_turn(context, grant.turn_id),
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
      show:,
      go_on: allowed,
    )
  }
  let ask =
    model_chain.ask(
      catalogue,
      context,
      grant,
      payer,
      id,
      models.turn_outbound(input),
      show,
      image_api.of_turn(context, grant.turn_id),
      handoff.route(_, grant),
    )
  // A summary for another model keeps its own scope on every route.
  let ask =
    model_chain.Ask(
      ..ask,
      input:,
      provider: fn(provider) { noted(ask.provider(provider)) },
      // A backup of a turn repeats in the same window as its primary.
      policy: fn(scoped: Context) { model_retry.of_turn(scoped.retry) },
      route: fn(scoped: Context) {
        case scoped.model == context.model, summary {
          True, _ -> route
          False, "" -> handoff.route(scoped, grant)
          False, _ -> compaction.scoped(scoped, grant)
        }
      },
    )
  let completion = model_chain.run(context, chain, ask, single)
  case summary {
    "" -> Nil
    kind -> compaction.report(context, payer, id, kind)
  }
  case completion {
    Error(model_chain.Stopped(response)) -> response
    Error(model_chain.Cooling(wait_ms)) -> {
      let primary = failures()
      case primary.refused, primary.asked_ms {
        // A send failed and no wait was named: the chain has parked the turn
        // only until a route is warm, an outage may last longer.
        [_, ..], None ->
          model_park.outage(context.database, grant.turn_id, wait_ms)
          |> slept(ended)
        _, _ -> reply.problem("models_cooling", 409)
      }
    }
    Error(model_chain.Exhausted) ->
      ended(reply.problem("models_exhausted", 409))
    Error(model_chain.NoRoute) -> ended(reply.problem("no_model_route", 409))
    Error(model_chain.Refused(refusal)) -> {
      use code <- refused(context, grant, refusal, ended)
      let primary = failures()
      let spare = spare_failures()
      let may_sleep = case spare.refused != [] || spare.open {
        // However the spare failed: a spare that may have answered ends the
        // turn, as any lost send does, and any other leaves the primary.
        True -> !spare.open
        False ->
          case code, chain, selected {
            Some(code), _, _ -> list.contains(passing, code)
            // The spare found no room: the primary is free after its wait.
            None, None, Ok(Some(_)) -> primary.refused != []
            None, None, Ok(None) | None, None, Error(_) | None, Some(_), _ ->
              False
          }
      }
      // Without an asked wait only a failed send tells that a wait may help.
      let pause = case long_wait(primary.asked_ms), code {
        Some(wait_ms), _ -> Some(Asked(wait_ms))
        None, Some(code) ->
          case list.contains(passing, code) {
            True -> Some(Outage)
            False -> None
          }
        None, None -> None
      }
      case pause, may_sleep && turn_access.still_holds(context, grant) {
        Some(pause), True -> {
          let refused = list.append(primary.refused, spare.refused)
          let failed = model_routes.Failed(..primary, refused:)
          Some(asleep(context, grant, failed, pause, ended))
        }
        _, _ -> money_wait.asleep(context, grant, payer, refusal)
      }
    }
    Ok(completion) -> woken(context, grant, completion, next)
  }
}

/// The same hub, whose additional models report how their sends fail.
fn watched(
  context: Context,
  noted: fn(models.Provider) -> models.Provider,
) -> Context {
  let additional =
    list.map(context.additional_models, fn(model) {
      model_setting.Model(..model, provider: noted(model.provider))
    })
  hub.Context(..context, additional_models: additional)
}

/// How long a turn sleeps: as long as the provider asked, or through an outage
/// of unknown length.
type Pause {
  Asked(wait_ms: Int)
  Outage
}

/// The asked wait, when it is longer than one that is sat out between two sends.
fn long_wait(asked: Option(Int)) -> Option(Int) {
  use wait_ms <- option.then(asked)
  case wait_ms > model_retry.hold_ms {
    True -> Some(wait_ms)
    False -> None
  }
}

/// The refused sends are marked, so that the turn that wakes passes over them.
/// A send that may still answer is given up first, so the turn sleeps until then.
fn asleep(
  context: Context,
  grant: identity.Grant,
  failed: model_routes.Failed,
  pause: Pause,
  ended: fn(Response) -> Response,
) -> Response {
  let at_least = case failed.open {
    True -> model_routes.abandoned_after_ms(context.retry) + 1000
    False -> 0
  }
  let parked = {
    use _ <- result.try(
      model_routes.mark_refused(context.database, failed.refused)
      |> result.replace_error(model_park.NotSaved),
    )
    case pause {
      Asked(wait_ms) -> {
        let wait_ms = int.max(wait_ms, at_least)
        model_park.park(context.database, grant.turn_id, wait_ms)
        |> result.replace(wait_ms)
      }
      Outage -> model_park.outage(context.database, grant.turn_id, at_least)
    }
  }
  slept(parked, ended)
}

/// The answer of a turn that now sleeps, or why it does not.
fn slept(
  parked: Result(Int, model_park.Awake),
  ended: fn(Response) -> Response,
) -> Response {
  case parked {
    Ok(wait_ms) -> {
      wisp.log_warning(
        "the provider cannot answer: the turn sleeps "
        <> int.to_string(wait_ms / 1000)
        <> " s",
      )
      reply.problem("models_cooling", 409)
    }
    Error(model_park.Exhausted) -> ended(reply.problem("models_exhausted", 409))
    Error(model_park.NotSaved) -> reply.problem("try_again", 503)
  }
}

/// An answer after other sends may end a wait: the next one counts anew.
fn woken(
  context: Context,
  grant: identity.Grant,
  completion: models.Completion,
  next: fn(models.Completion) -> Response,
) -> Response {
  use <- bool.lazy_guard(completion.retries == [], fn() { next(completion) })
  case model_routes.unpark(context.database, grant.turn_id) {
    Ok(Nil) -> next(completion)
    Error(_) ->
      refused_call.after_answer(
        reply.problem("try_again", 503),
        saved: completion.save_failure == None,
      )
  }
}

/// `refused_call` accounts for and logs the refusal. A turn is then told that
/// its model is unavailable only with proof, so that the person chooses another
/// one. `slept` may put an unanswered turn to sleep instead; it gets the code
/// of the last send, or nothing when a limit stopped one. Only a refusal that
/// no repeat can change goes through `ended`.
fn refused(
  context: Context,
  grant: identity.Grant,
  refusal: models.Refusal,
  ended: fn(Response) -> Response,
  slept: fn(Option(String)) -> Option(Response),
) -> Response {
  let failed = fn(response) {
    case refused_call.is_final(refusal) {
      True -> ended(response)
      False -> response
    }
  }
  case refusal {
    models.OutcomeUnknown(code:, ..) ->
      case slept(Some(code)) {
        Some(asleep) -> asleep
        None -> {
          let response = refused_call.response(context, grant, refusal)
          case list.contains(lasting, code) {
            True -> reply.problem("model_unavailable", 409)
            False -> response
          }
          |> failed
        }
      }
    models.AdmissionDenied(..)
    | models.BudgetExhausted
    | models.PersonLimitReached
    | models.TeamLimitReached
    | models.KeyLimitReached
    | models.TurnLimitReached
    | models.TurnRequestsExhausted
    | models.ContextRefused ->
      case slept(None) {
        Some(asleep) -> asleep
        None -> failed(refused_call.response(context, grant, refusal))
      }
    models.RequestIdReused -> handed_over(context, grant)
    models.RouteNotAllowed
    | models.InvalidInput
    | models.ImagesNotAllowed
    | models.UnknownImage
    | models.ImagesUnavailable(..)
    | models.AlreadyRequested
    | models.AlreadyReleased
    | models.MeterUnavailable
    | models.MeterRefused(..)
    | models.AnswersUnavailable(..) ->
      failed(refused_call.response(context, grant, refusal))
  }
}

/// An engine repeats a request word for word, so a hub that finds another one
/// under the id has restarted with other prices, limits or code. Nothing is
/// sent in this claim. The next owner of the turn asks under an id of its own.
fn handed_over(context: Context, grant: identity.Grant) -> Response {
  let identity.Grant(turn_id:, claim_number:, ..) = grant
  case sessions.release_claim(context.database, turn_id, claim_number) {
    Ok(Nil) -> {
      wisp.log_warning("another request under the same id: " <> turn_id)
      reply.problem("claim_lost", 409)
    }
    Error(refusal) -> reply.refuse(refusal)
  }
}
