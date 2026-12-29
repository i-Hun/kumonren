//// A dedicated turn stream listener. No fallback to Wisp or the OpenAI API.

import gleam/bytes_tree
import gleam/http.{Get}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/option.{None}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import hub/company
import hub/config.{type Config}
import hub/context.{type Context}
import hub/turn_events
import hub/turn_wakes
import jobs
import mist
import pog
import storage

pub fn start(
  config: Config,
  pool: pog.Config,
  database: pog.Connection,
) -> Result(Nil, actor.StartError) {
  storage.install_writer("kumonren_events", jobs.check_stream_writer)
  let context = context.build(database, config, None)
  let http =
    mist.new(handle(_, context))
    |> mist.bind(config.bind)
    |> mist.port(config.port)
  supervisor.new(supervisor.RestForOne)
  |> supervisor.add(pog.supervised(pool))
  |> turn_wakes.add(context, config.direct_url)
  |> supervisor.add(mist.supervised(http))
  |> company.add(config.company)
  |> supervisor.start
  |> result.replace(Nil)
}

pub fn handle(
  request: Request(mist.Connection),
  context: Context,
) -> Response(mist.ResponseData) {
  case request.method, request.path {
    Get, "/healthz" -> empty(200)
    Get, "/api/v1/turns/" <> rest ->
      // path_segments would silently remove empty and dot segments.
      case string.split_once(rest, "/") {
        Ok(#(id, "events")) if id != "" && id != "." && id != ".." ->
          turn_events.handle(request, context, id)
        _ -> empty(404)
      }
    _, _ -> empty(404)
  }
}

fn empty(status: Int) -> Response(mist.ResponseData) {
  response.new(status) |> response.set_body(mist.Bytes(bytes_tree.new()))
}
