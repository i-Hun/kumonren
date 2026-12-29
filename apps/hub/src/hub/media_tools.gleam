//// The paid media tools of a turn, each there only with its server.

import gleam/bool
import gleam/list
import gleam/option.{Some}
import hub/context.{type Context}
import hub/drawing_tool
import hub/held_call.{type Call}
import hub/media.{type Media}
import hub/watching_tool
import wisp.{type Response}

/// The tools of this installation.
pub fn offered(media: Media) -> List(String) {
  [
    #(drawing_tool.image, option.is_some(media.drawer)),
    #(drawing_tool.video, option.is_some(media.filmer)),
    #(watching_tool.tool, option.is_some(media.watcher)),
  ]
  |> list.filter(fn(entry) { entry.1 })
  |> list.map(fn(entry) { entry.0 })
}

/// Runs a call that the grant of the turn has, inside `holding`, and leaves any
/// other to the caller.
pub fn run_or(
  context: Context,
  call: Call,
  holding: fn(fn() -> Response) -> Response,
  otherwise: fn() -> Response,
) -> Response {
  use <- bool.lazy_guard(!list.contains(call.grant.tools, call.tool), otherwise)
  let run = fn(tool) {
    use <- holding
    use _ <- held_call.may_work(context, call.grant)
    tool()
  }
  let media = context.media
  case call.tool, media.drawer, media.filmer, media.watcher {
    "generate_image", Some(drawer), _, _
    | "generate_video", _, Some(drawer), _
    -> run(fn() { drawing_tool.run(context, drawer, call) })
    "watch_video", _, _, Some(watcher) ->
      run(fn() { watching_tool.run(context, watcher, call) })
    _, _, _, _ -> otherwise()
  }
}
