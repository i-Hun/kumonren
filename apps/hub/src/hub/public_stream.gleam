//// Dispatches streaming routes of the public API and the OpenAI API
//// before Wisp handles the request.

import gleam/http/request.{type Request as HttpRequest} as http_request
import gleam/http/response.{type Response as HttpResponse}
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/drain
import hub/openai_api
import hub/public_api.{AboutCaller, Answer, ForPrograms, Stream, WithoutSession}
import hub/route_path
import mist

/// The handler of the server: a streaming route and the OpenAI API go to Mist,
/// every other request to `wisp_handler`. A stop waits for all but the streaming
/// routes: their readers go on at another hub from the last event that they got.
pub fn mist_handler(
  wisp_handler: fn(HttpRequest(mist.Connection)) ->
    HttpResponse(mist.ResponseData),
  context: Context,
  open: drain.Open,
) -> fn(HttpRequest(mist.Connection)) -> HttpResponse(mist.ResponseData) {
  fn(request) {
    case stream(http_request.path_segments(request)) {
      Some(#(run, values)) -> run(request, context, values)
      None -> {
        use <- drain.counted(open)
        openai_api.serve(request, context, wisp_handler)
      }
    }
  }
}

fn stream(
  segments: List(String),
) -> Option(
  #(
    fn(HttpRequest(mist.Connection), Context, List(String)) ->
      HttpResponse(mist.ResponseData),
    List(String),
  ),
) {
  case segments {
    ["api", "v1", ..path] ->
      list.find_map(public_api.routes(), fn(route) {
        case route.run {
          Stream(run) ->
            route_path.values(route.path, path)
            |> option.map(fn(values) { #(run, values) })
            |> option.to_result(Nil)
          Answer(_) | AboutCaller(_) | ForPrograms(_) | WithoutSession(_) ->
            Error(Nil)
        }
      })
      |> option.from_result
    _ -> None
  }
}
