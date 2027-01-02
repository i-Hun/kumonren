//// The ordered routes of one request, each its own `models.complete`
//// request. The next is asked only after refusals that cannot have been billed.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/model_chain_key
import hub/model_chain_route.{type Route, Route}
import hub/model_chain_sends
import hub/model_choice
import hub/model_park
import hub/model_retry
import hub/reply
import hub/turn_access
import identity
import model_routes
import models
import storage
import wisp.{type Response}

pub const purposes = [
  "chat", "card", "subagent", "specialist", "review", "scheduled", "judge",
  "compaction",
]

pub type Chain {
  Chain(backups: List(String))
}

/// What a chain sends, and what differs between its callers.
pub type Ask {
  Ask(
    /// Every model of the hub: the context of a turn may name only its own.
    catalogue: Context,
    grant: identity.Grant,
    payer: String,
    id: String,
    input: models.TurnInput,
    show: Option(fn(String, String) -> Result(Nil, models.NotShown)),
    meter: fn(Context) -> models.Meter,
    route: fn(Context) -> models.Route,
    provider: fn(models.Provider) -> models.Provider,
    policy: fn(Context) -> models.Policy,
    image: models.ImageSource,
    allowed: fn() -> Bool,
    go_on: fn() -> Bool,
    affordable: fn(models.Route) -> Bool,
    waiting: Waiting,
  )
}

/// What happens when every route cools.
pub type Waiting {
  /// The turn waits for the earliest reset.
  Park
  /// The caller asks again itself, or does without an answer.
  Later
}

pub type Halt {
  Refused(models.Refusal)
  Stopped(Response)
  Cooling(wait_ms: Int)
  Exhausted
  NoRoute
}

/// A request of a turn, with its images, meter and permission.
pub fn ask(
  catalogue: Context,
  context: Context,
  grant: identity.Grant,
  payer: String,
  id: String,
  input: String,
  show: Option(fn(String, String) -> Result(Nil, models.NotShown)),
  image: models.ImageSource,
  route: fn(Context) -> models.Route,
) -> Ask {
  let allowed = fn() { turn_access.still_holds(context, grant) }
  Ask(
    catalogue:,
    grant:,
    payer:,
    id:,
    input: models.exact_turn_input(input),
    show:,
    meter: fn(scoped: Context) {
      // An executor keeps the answer the lead has set aside.
      let answer = case payer == grant.turn_id {
        True -> scoped.answer_route
        False -> context.answer_route
      }
      context.meter(grant, answer)
    },
    route:,
    provider: fn(provider) { models.before_send(provider, None, allowed).0 },
    policy: fn(scoped: Context) { model_retry.holding(scoped.retry) },
    image:,
    allowed:,
    go_on: allowed,
    affordable: fn(_) { True },
    waiting: Park,
  )
}

type Run {
  Run(
    context: Context,
    ask: Ask,
    request: model_chain_route.Request,
    /// The route that may have answered already.
    owner: Option(Int),
    /// Milliseconds until the routes that cool may be asked again.
    waits: List(Int),
    /// The last refusal of a price or a cap.
    capped: Option(models.Refusal),
    /// The credentials that refused a model of this request for its rate, with
    /// the shortest wait that they asked for.
    limited: List(#(String, Int)),
  )
}

/// `single` sends a request that has no chain.
pub fn run(
  context: Context,
  chain: Option(Chain),
  ask: Ask,
  single: fn() -> Result(models.Completion, models.Refusal),
) -> Result(models.Completion, Halt) {
  // A request that a chain sent stays with it when the backups are removed.
  case model_chain_sends.kept(context, ask.id, chain, Chain([])) {
    Ok(None) -> single() |> result.map_error(Refused)
    Ok(Some(chain)) -> complete(context, chain, ask)
    Error(failure) -> Error(unread(failure))
  }
}

pub fn complete(
  context: Context,
  chain: Chain,
  ask: Ask,
) -> Result(models.Completion, Halt) {
  let names = [
    context.model,
    ..list.filter(chain.backups, fn(name) { name != context.model })
  ]
  use plan <- result.try(
    model_chain_sends.plan(context, ask.id, names) |> result.map_error(unread),
  )
  let routes =
    list.index_map(plan.places, fn(place, position) {
      let #(name, slot) = place
      let scoped = model_choice.backup(context, ask.catalogue, name)
      Route(position, slot, name, scoped)
    })
  let run =
    Run(
      context:,
      ask:,
      request: model_chain_route.Request(
        context:,
        input: models.turn_outbound(ask.input),
        affordable: fn(scoped) { ask.affordable(ask.route(scoped)) },
        started_ms: context.timer.now_ms(),
      ),
      owner: plan.owner,
      waits: [],
      capped: None,
      limited: [],
    )
  use routes <- result.try(case plan.owner {
    Some(owner) -> Ok(list.drop(routes, owner))
    None ->
      model_chain_key.ordered(context.database, routes, fn(route) {
        option.map(route.context, fn(scoped) { #(route.name, scoped.quota) })
      })
      |> result.map_error(unread)
  })
  next(run, list.take(routes, plan.most))
}

/// Stops a move to another model when a send may have been answered.
fn unless_unknown(
  run: Run,
  refusal: models.Refusal,
  move: fn() -> Result(models.Completion, Halt),
) -> Result(models.Completion, Halt) {
  case model_chain_sends.has_unknown(run.context, run.ask.id) {
    Ok(False) -> move()
    Ok(True) -> Error(Refused(refusal))
    Error(failure) -> Error(unread(failure))
  }
}

fn unread(failure: storage.Failure) -> Halt {
  Refused(model_choice.unread(failure))
}

fn next(run: Run, routes: List(Route)) -> Result(models.Completion, Halt) {
  case routes {
    [] -> exhausted(run)
    [route, ..rest] ->
      case route.context {
        None -> skip(run, route, "not_in_catalogue", "", rest)
        Some(scoped) -> check(run, route, scoped, rest)
      }
  }
}

fn skip(
  run: Run,
  route: Route,
  reason: String,
  until: String,
  rest: List(Route),
) -> Result(models.Completion, Halt) {
  use _ <- result.try(
    model_routes.record_skip(
      run.context.database,
      model_routes.skip(run.ask.id, route.name, route.position, reason, until),
    )
    |> result.map_error(unread),
  )
  next(run, rest)
}

fn check(
  run: Run,
  route: Route,
  scoped: Context,
  rest: List(Route),
) -> Result(models.Completion, Halt) {
  // A route that may have answered is asked again under its own ids.
  use <- bool.lazy_guard(run.owner == Some(route.position), fn() {
    send(run, route, scoped, rest)
  })
  use found <- result.try(
    model_chain_route.obstacle(run.request, route, scoped)
    |> result.map_error(unread),
  )
  case found {
    None -> send(run, route, scoped, rest)
    Some(model_chain_route.Cools(reset)) -> {
      let run = Run(..run, waits: [reset.left_ms, ..run.waits])
      skip(run, route, "cooling", reset.at, rest)
    }
    Some(model_chain_route.Unfit(reason)) -> skip(run, route, reason, "", rest)
  }
}

fn send(
  run: Run,
  route: Route,
  scoped: Context,
  rest: List(Route),
) -> Result(models.Completion, Halt) {
  let Run(context:, ask:, ..) = run
  let Ask(grant:, payer:, id:, input:, show:, ..) = ask
  use provider <- result.try(option.to_result(
    scoped.provider,
    Stopped(reply.problem("provider_not_configured", 503)),
  ))
  let #(provider, refused) =
    model_routes.observed(ask.provider(provider), context.database)
  // A route that cooled gets one probe, not another series of repeats. So does
  // a model of a credential that has refused another one.
  use cooled <- result.try(
    model_chain_key.cooled(context.database, route.name, scoped.quota)
    |> result.map_error(unread),
  )
  let elapsed = context.timer.now_ms() - run.request.started_ms
  let policy = model_routes.within(context.retry, ask.policy(scoped), elapsed)
  let waited = list.key_find(run.limited, scoped.quota)
  use policy <- result.try(case cooled || result.is_ok(waited) {
    True -> Ok(model_routes.once(policy))
    False -> {
      use sibling <- result.map(
        model_chain_route.has_sibling(run.request, scoped.quota, rest)
        |> result.map_error(unread),
      )
      case sibling {
        True -> model_routes.moving_on_limit(policy)
        False -> policy
      }
    }
  })
  let completion =
    models.complete_turn(
      model_routes.passing_refused(ask.meter(scoped), context.database),
      context.answers,
      provider,
      policy,
      context.timer,
      ask.route(scoped),
      spare: None,
      database: context.database,
      request_id: model_routes.route_id(id, route.slot),
      turn_id: payer,
      account: context.account,
      period: context.period,
      route: route.name,
      input:,
      image: ask.image,
      turn_limit_micro: int.min(
        context.turn_limit_micro,
        scoped.turn_limit_micro,
      ),
      turn_request_limit: int.min(
        context.turn_request_limit,
        scoped.turn_request_limit,
      ),
      show:,
      go_on: ask.go_on,
    )
  case completion, refused() {
    Ok(done), _ -> {
      let settled = {
        use _ <- result.try(case cooled {
          True ->
            model_chain_key.warmed(context.database, route.name, scoped.quota)
          False -> Ok(Nil)
        })
        case ask.waiting {
          Park -> model_routes.unpark(context.database, grant.turn_id)
          Later -> Ok(Nil)
        }
      }
      model_chain_sends.answered(done, settled) |> result.map_error(unread)
    }
    Error(refusal), Some(why) -> {
      let #(ms, reason, limited) = case why {
        model_routes.QuotaRefused(ms) -> {
          let shortest = int.min(ms, result.unwrap(waited, ms))
          let limited = list.key_set(run.limited, scoped.quota, shortest)
          #(ms, "quota", limited)
        }
        model_routes.RouteRefused(ms) -> #(ms, "unavailable", run.limited)
      }
      use _ <- result.try(
        model_chain_key.refused(
          context.database,
          route.name,
          scoped.quota,
          why,
          option.from_result(waited),
        )
        |> result.map_error(unread),
      )
      use <- bool.guard(!ask.allowed(), Error(Refused(refusal)))
      use <- unless_unknown(run, refusal)
      use reset <- result.try(
        model_routes.cooling(context.database, [
          model_chain_key.of_route(route.name),
        ])
        |> result.map_error(unread),
      )
      let until = option.map(reset, fn(reset) { reset.at }) |> option.unwrap("")
      let run = Run(..run, waits: [ms, ..run.waits], limited:)
      skip(run, route, reason, until, rest)
    }
    Error(refusal), None -> {
      let money =
        refusal == models.BudgetExhausted || refusal == models.TurnLimitReached
      use <- bool.lazy_guard(!money || route.position == 0, fn() {
        Error(Refused(refusal))
      })
      use <- unless_unknown(run, refusal)
      skip(Run(..run, capped: Some(refusal)), route, "price", "", rest)
    }
  }
}

/// Parks the turn until the earliest reset, or says why nothing can answer.
fn exhausted(run: Run) -> Result(models.Completion, Halt) {
  case list.sort(run.waits, int.compare), run.capped {
    [soonest, ..], _ ->
      case run.ask.waiting {
        Later -> Error(Cooling(soonest))
        Park ->
          case
            model_park.park(
              run.context.database,
              run.ask.grant.turn_id,
              soonest,
            )
          {
            Ok(Nil) -> Error(Cooling(soonest))
            Error(model_park.Exhausted) -> Error(Exhausted)
            Error(model_park.NotSaved) ->
              Error(Stopped(reply.problem("try_again", 503)))
          }
      }
    [], Some(refusal) -> Error(Refused(refusal))
    [], None -> Error(NoRoute)
  }
}
