import gleam/dict
import gleam/erlang/process
import gleam/option.{None, Some}
import model_routes
import models/domain
import models/input
import models/ports
import pog

const request = "{\"messages\":[]}"

fn send(
  shown: String,
) -> #(domain.Failure, option.Option(model_routes.Refused)) {
  // Nothing is written for a send that showed text, so no database is needed.
  let database = pog.named_connection(process.new_name("unused"))
  let provider =
    ports.Provider(send: fn(sent) {
      let _ = option.map(sent.show, fn(show) { show(shown) })
      Error(ports.Interrupted(domain.Refused(429, domain.NotAsked)))
    })
  let #(observed, refused) = model_routes.observed(provider, database)
  let assert Ok(input) = input.parse(request)
  let assert Error(ports.Interrupted(failure)) =
    observed.send(ports.Request(
      request_id: "t/model-1",
      route: "a",
      input:,
      images: dict.new(),
      max_output_tokens: 10,
      cache_hints: False,
      show: Some(fn(_) { Ok(Nil) }),
    ))
  #(failure, refused())
}

pub fn a_refusal_after_shown_text_never_passes_to_another_route_test() -> Nil {
  let #(failure, refused) = send("half an answer")
  assert failure == domain.Lost("partial_reply")
  assert refused == None
}

pub fn send_ids_of_backups_name_their_request_test() -> Nil {
  assert model_routes.route_id("t/model-1", 0) == "t/model-1"
  assert model_routes.route_id("t/model-1", 1) == "t/model-1/spare"
  assert model_routes.route_id("t/model-1", 3) == "t/model-1/spare-3"
  assert model_routes.backup_of("t/model-1/spare-3/2") == Some("t/model-1")
  assert model_routes.backup_of("t/model-1/2") == None
}

pub fn a_route_that_cannot_read_the_request_is_unfit_test() -> Nil {
  let assert Ok(blind) =
    domain.route(
      name: "a",
      price_version: "test",
      input_price: 1,
      output_price: 1,
      max_output_tokens: 10,
    )
  let image =
    "{\"messages\":[{\"role\":\"tool\",\"tool_call_id\":\"1\",\"content\":\"shot\",\"image\":\"a.png\"}]}"
  assert model_routes.unfit(blind, 100_000, image)
    == Some(model_routes.NoImages)
  assert model_routes.unfit(blind, 1, request) == Some(model_routes.TooLarge)
  assert model_routes.unfit(blind, 100_000, request) == None
}
