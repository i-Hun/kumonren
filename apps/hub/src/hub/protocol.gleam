//// The version of what engine and launcher say to this hub. During an upgrade
//// both sides of it run at once, and a part may stay behind.

import gleam/bool
import gleam/http/request
import gleam/int
import gleam/result
import hub/reply
import wisp.{type Request, type Response}

/// Raise it, and the number of the engine or the launcher, with a change that an
/// older hub cannot serve.
pub const newest = 1

/// Raise it with a change that leaves behind who sends a smaller number. Release
/// 0.2.0 sends none, which counts as 0.
pub const oldest = 0

/// A refused request did nothing. 503 makes the other side wait and ask again,
/// also one that does not know the code: no turn fails because of it.
pub fn require(request: Request, next: fn() -> Response) -> Response {
  require_between(request, oldest, newest, next)
}

pub fn require_between(
  request: Request,
  oldest oldest: Int,
  newest newest: Int,
  next next: fn() -> Response,
) -> Response {
  let number = case request.get_header(request, "x-kumonren-protocol") {
    Error(Nil) -> 0
    // Only a later release could write something else.
    Ok(text) -> int.parse(text) |> result.unwrap(newest + 1)
  }
  use <- bool.lazy_guard(number < oldest, fn() {
    reply.problem("protocol_too_old", 503)
  })
  use <- bool.lazy_guard(number > newest, fn() {
    reply.problem("protocol_too_new", 503)
  })
  next()
}
