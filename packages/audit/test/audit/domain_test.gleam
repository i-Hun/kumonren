//// Rules of the audit journal, without a database.

import audit/domain
import gleam/dict
import gleam/json
import gleam/string

const limit = 128

fn facts() -> dict.Dict(String, domain.Fact) {
  dict.from_list([
    #("count", domain.Number(3)),
    #("digest", domain.Code("sha256:abc-123_./")),
  ])
}

fn refused(result: Result(domain.Event, domain.Invalid)) -> domain.Invalid {
  let assert Error(invalid) = result
  invalid
}

fn turn(turn_id: String) -> domain.Invalid {
  refused(domain.event(turn_id, "kind", dict.new()))
}

fn kind(kind: String) -> domain.Invalid {
  refused(domain.event("turn", kind, dict.new()))
}

fn facts_named(name: String) -> dict.Dict(String, domain.Fact) {
  dict.from_list([#(name, domain.Code("ok_code"))])
}

fn fact_name(name: String) -> domain.Invalid {
  refused(domain.event("turn", "kind", facts_named(name)))
}

fn facts_with_code(
  name: String,
  code: String,
) -> dict.Dict(String, domain.Fact) {
  dict.from_list([#(name, domain.Code(code))])
}

fn fact_code(name: String, code: String) -> domain.Invalid {
  refused(domain.event("turn", "kind", facts_with_code(name, code)))
}

pub fn valid_event_keeps_its_fields_test() -> Nil {
  let assert Ok(event) = domain.event("turn-1", "user.message", facts())
  assert domain.turn_id(event) == "turn-1"
  assert domain.kind(event) == "user.message"
  assert domain.facts(event) == facts()
}

pub fn invalid_turn_id_is_named_test() -> Nil {
  let too_long = string.repeat("a", limit + 1)
  assert turn("") == domain.InvalidTurnId
  assert turn("a b") == domain.InvalidTurnId
  assert turn("a\nb") == domain.InvalidTurnId
  assert turn("ж") == domain.InvalidTurnId
  assert turn(too_long) == domain.InvalidTurnId
}

pub fn invalid_kind_is_named_test() -> Nil {
  let too_long = string.repeat("a", limit + 1)
  assert kind("") == domain.InvalidKind
  assert kind("a b") == domain.InvalidKind
  assert kind("a\nb") == domain.InvalidKind
  assert kind("ж") == domain.InvalidKind
  assert kind(too_long) == domain.InvalidKind
}

pub fn invalid_fact_name_is_named_test() -> Nil {
  let too_long = string.repeat("a", limit + 1)
  assert fact_name("") == domain.InvalidFactName
  assert fact_name("a b") == domain.InvalidFactName
  assert fact_name("a\nb") == domain.InvalidFactName
  assert fact_name("ж") == domain.InvalidFactName
  assert fact_name(too_long) == domain.InvalidFactName
}

pub fn invalid_code_is_named_test() -> Nil {
  let too_long = string.repeat("a", limit + 1)
  assert fact_code("digest", "") == domain.InvalidCode("digest")
  assert fact_code("digest", "a b") == domain.InvalidCode("digest")
  assert fact_code("digest", "a\nb") == domain.InvalidCode("digest")
  assert fact_code("digest", "ж") == domain.InvalidCode("digest")
  assert fact_code("digest", too_long) == domain.InvalidCode("digest")
}

pub fn limit_characters_pass_test() -> Nil {
  let allowed = string.repeat("a", limit)
  let assert Ok(event) =
    domain.event(allowed, allowed, facts_with_code(allowed, allowed))
  assert domain.turn_id(event) == allowed
  assert domain.kind(event) == allowed
  assert domain.facts(event) == facts_with_code(allowed, allowed)
}

pub fn describe_hides_the_refused_value_test() -> Nil {
  let prose = "the report says the user asked"
  let code_detail = fact_code("digest", prose) |> domain.describe
  assert !string.contains(code_detail, prose)
  assert string.contains(code_detail, "digest")
  let bad_name = "bad fact name"
  let name_detail = fact_name(bad_name) |> domain.describe
  assert !string.contains(name_detail, bad_name)
  let bad_turn = "bad turn id"
  assert !string.contains(domain.describe(turn(bad_turn)), bad_turn)
}

pub fn facts_survive_json_test() -> Nil {
  let samples =
    dict.from_list([
      #("zero", domain.Number(0)),
      #("negative", domain.Number(-7)),
      #("big", domain.Number(9_007_199_254_740_993)),
      #("digest", domain.Code("sha256:abc-123_./")),
    ])
  let text = samples |> domain.facts_to_json |> json.to_string
  assert domain.facts_from_json(text) == Ok(samples)
}

pub fn from_json_refuses_a_float_test() -> Nil {
  let assert Error(domain.FactsNotRead(_)) =
    domain.facts_from_json("{\"count\": 1.5}")
  Nil
}

pub fn from_json_refuses_a_bool_test() -> Nil {
  let assert Error(domain.FactsNotRead(_)) =
    domain.facts_from_json("{\"count\": true}")
  Nil
}

pub fn from_json_refuses_a_nested_object_test() -> Nil {
  let assert Error(domain.FactsNotRead(_)) =
    domain.facts_from_json("{\"count\": {\"n\": 1}}")
  Nil
}
