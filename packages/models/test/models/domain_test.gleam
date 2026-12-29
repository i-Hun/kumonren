//// Rules of the models module, without any infrastructure.

import gleam/list
import gleam/string
import models
import models/domain

fn valid_route(
  input_price: Int,
  output_price: Int,
  max_output_tokens: Int,
) -> domain.Route {
  let assert Ok(route) =
    domain.route(
      name: "model-a",
      price_version: "v1",
      input_price: input_price,
      output_price: output_price,
      max_output_tokens: max_output_tokens,
    )
  route
}

fn field_of(result: Result(a, domain.Invalid)) -> String {
  let assert Error(domain.InvalidField(field:)) = result
  field
}

pub fn route_refuses_bad_configuration_test() -> Nil {
  assert field_of(domain.route(
      name: "",
      price_version: "v1",
      input_price: 1,
      output_price: 1,
      max_output_tokens: 1,
    ))
    == "name"
  assert field_of(domain.route(
      name: "model-a",
      price_version: "",
      input_price: 1,
      output_price: 1,
      max_output_tokens: 1,
    ))
    == "price_version"
  assert field_of(domain.route(
      name: "model-a",
      price_version: "v1",
      input_price: 0,
      output_price: 1,
      max_output_tokens: 1,
    ))
    == "input_price"
  assert field_of(domain.route(
      name: "model-a",
      price_version: "v1",
      input_price: 1,
      output_price: 0,
      max_output_tokens: 1,
    ))
    == "output_price"
  assert field_of(domain.route(
      name: "model-a",
      price_version: "v1",
      input_price: 1,
      output_price: 1,
      max_output_tokens: 0,
    ))
    == "max_output_tokens"
}

pub fn route_names_follow_the_identifier_rule_test() -> Nil {
  let route = fn(name: String, price_version: String) {
    domain.route(
      name: name,
      price_version: price_version,
      input_price: 1,
      output_price: 1,
      max_output_tokens: 1,
    )
  }
  assert field_of(route("@cf/x", "v1")) == "name"
  assert field_of(route("vendor model", "v1")) == "name"
  assert field_of(route(string.repeat("a", 129), "v1")) == "name"
  assert field_of(route("model-a", "v 1")) == "price_version"
  let assert Ok(accepted) = route("vendor/model-1.5:free", "v1")
  assert domain.name(accepted) == "vendor/model-1.5:free"
}

pub fn rounding_charges_at_least_one_test() -> Nil {
  let cheap = valid_route(1, 1, 100)
  assert domain.cost_micro(cheap, 1, 0, domain.no_cache) == 1
  assert domain.cost_micro(cheap, 0, 1, domain.no_cache) == 1
}

pub fn prototype_prices_round_once_test() -> Nil {
  let chat = valid_route(500_000, 2_000_000, 100)
  list.each([#(1, 1), #(2, 0), #(3, 2), #(100, 100)], fn(pair) {
    let input_tokens = pair.0
    let output_tokens = pair.1
    assert domain.cost_micro(chat, input_tokens, output_tokens, domain.no_cache)
      == { input_tokens + 1 } / 2 + output_tokens * 2
  })
}

pub fn maximum_covers_any_usage_within_bounds_test() -> Nil {
  let chat = valid_route(500_000, 2_000_000, 100)
  let input = "hello"
  let maximum = domain.maximum_micro(chat, input, images: 0)
  // The bound counts every byte of the input and the room for the template.
  assert maximum == domain.cost_micro(chat, 5 + 1024, 100, domain.no_cache)
  assert maximum >= domain.cost_micro(chat, 1, 0, domain.no_cache)
  assert maximum >= domain.cost_micro(chat, 5 + 1024, 0, domain.no_cache)
  assert maximum >= domain.cost_micro(chat, 0, 100, domain.no_cache)
}

pub fn no_request_costs_less_than_the_smallest_one_test() -> Nil {
  let chat = valid_route(500_000, 2_000_000, 100)
  let smallest = models.smallest_request_micro(chat)
  assert smallest == domain.cost_micro(chat, 1024, 100, domain.no_cache)
  assert smallest == domain.maximum_micro(chat, "", images: 0)
}

pub fn multibyte_input_counts_bytes_test() -> Nil {
  let chat = valid_route(1_000_000, 1_000_000, 1)
  let one_byte = domain.maximum_micro(chat, "a", images: 0)
  let two_bytes = domain.maximum_micro(chat, "ж", images: 0)
  assert two_bytes - one_byte == 1
}

pub fn digest_is_lower_hex_sha256_test() -> Nil {
  assert domain.digest("abc")
    == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
}
