//// One route of a chain and why a request may pass over it.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/model_chain_key
import model_routes
import storage

/// `slot` picks the send ids, which stay those of the model that used them.
pub type Route {
  Route(position: Int, slot: Int, name: String, context: Option(Context))
}

/// What all routes of one request share.
pub type Request {
  Request(
    /// Of the first route, whose time they all use.
    context: Context,
    input: String,
    affordable: fn(Context) -> Bool,
    started_ms: Int,
  )
}

/// Why a route is passed over without a send.
pub type Obstacle {
  Cools(model_routes.Reset)
  Unfit(reason: String)
}

pub fn obstacle(
  request: Request,
  route: Route,
  scoped: Context,
) -> Result(Option(Obstacle), storage.Failure) {
  let is_backup = route.position > 0
  let unfit =
    model_routes.unfit(scoped.route, scoped.input_tokens, request.input)
  case unfit {
    Some(model_routes.TooLarge) if is_backup ->
      Ok(Some(Unfit("context_too_large")))
    Some(model_routes.NoImages) if is_backup -> Ok(Some(Unfit("no_images")))
    Some(model_routes.TooLarge) | Some(model_routes.NoImages) | None -> {
      use <- bool.lazy_guard(is_backup && !request.affordable(scoped), fn() {
        Ok(Some(Unfit("price")))
      })
      use cooling <- result.map(model_chain_key.cooling(
        request.context.database,
        route.name,
        scoped.quota,
      ))
      let elapsed = request.context.timer.now_ms() - request.started_ms
      let fits = model_routes.fits(request.context.retry, scoped.retry, elapsed)
      case cooling {
        Some(reset) -> Some(Cools(reset))
        None if fits -> None
        None -> Some(Unfit("no_time"))
      }
    }
  }
}

/// Whether another model of this credential can be asked next.
pub fn has_sibling(
  request: Request,
  quota: String,
  rest: List(Route),
) -> Result(Bool, storage.Failure) {
  case rest {
    [] -> Ok(False)
    [Route(context: Some(other), ..) as route, ..rest] if other.quota == quota -> {
      use found <- result.try(obstacle(request, route, other))
      case found {
        None -> Ok(True)
        Some(_) -> has_sibling(request, quota, rest)
      }
    }
    [_, ..rest] -> has_sibling(request, quota, rest)
  }
}
