//// The prompt cache in the request to an OpenAI-compatible endpoint, in its
//// reply and in the price.

import gleam/dict
import gleam/list
import gleam/option.{None}
import gleam/string
import models/complete/body
import models/complete/reply
import models/complete/stream
import models/domain
import models/input
import models/ports

const tools =
  "[{\"type\":\"function\",\"function\":{\"name\":\"read\",\"description\":\"Read\",\"parameters\":{\"type\":\"object\"}}}]"

const task =
  "{\"role\":\"system\",\"content\":\"rules\"},{\"role\":\"user\",\"content\":\"task\"}"

fn step(number: String) -> String {
  "{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[{\"id\":\""
  <> number
  <> "\",\"type\":\"function\",\"function\":{\"name\":\"read\",\"arguments\":\"{}\"}}]},"
  <> "{\"role\":\"tool\",\"tool_call_id\":\""
  <> number
  <> "\",\"content\":\"text "
  <> number
  <> "\"}"
}

fn status(number: String) -> String {
  "{\"role\":\"user\",\"content\":\"status " <> number <> "\"}"
}

fn sent(messages: List(String), hints: Bool) -> String {
  append_to(messages, hints, 0)
}

fn append_to(messages: List(String), hints: Bool, prefix: Int) -> String {
  let text =
    "{\"messages\":["
    <> string.join(messages, ",")
    <> "],\"tools\":"
    <> tools
    <> "}"
  let assert Ok(checked) = input.parse(text)
  let request =
    ports.Request(
      request_id: "r",
      route: "model-a",
      input: input.with_prefix(checked, prefix),
      images: dict.new(),
      max_output_tokens: 100,
      cache_hints: hints,
      show: None,
    )
  let assert Ok(body) =
    body.encode(
      request,
      input.content(checked),
      effort: "",
      plan: False,
      more: [],
    )
  body
}

pub fn a_step_repeats_the_bytes_of_the_one_before_it_test() -> Nil {
  let first = sent([task, step("1"), status("1")], False)
  let second = sent([task, step("1"), step("2"), status("2")], False)
  let assert [kept, _] =
    string.split(first, ",{\"role\":\"user\",\"content\":\"status 1")
  // Tools and instructions are a part of what is kept.
  assert string.contains(kept, "\"tools\":")
  assert string.contains(kept, "text 1")
  assert string.starts_with(second, kept <> ",")
  assert !string.contains(second, "cache_control")
}

pub fn appending_a_new_pair_does_not_move_the_paid_cache_marks_test() -> Nil {
  let previous = sent([task, step("1"), status("1")], True)
  let extended =
    append_to(
      [task, step("1"), status("1"), step("2"), status("handoff")],
      True,
      5,
    )
  assert string.starts_with(extended, string.drop_end(previous, 2) <> ",")
  assert string.ends_with(
    extended,
    step("2") <> "," <> status("handoff") <> "]}",
  )
}

pub fn the_marks_end_the_instructions_and_the_last_result_test() -> Nil {
  let mark = ",\"cache_control\":{\"type\":\"ephemeral\"}}"
  let body = sent([task, step("1"), step("2"), status("2")], True)
  assert string.contains(body, "\"content\":\"rules\"" <> mark)
  assert string.contains(body, "\"content\":\"text 2\"" <> mark)
  // The status line changes with every request and has no mark.
  assert string.contains(body, "\"content\":\"status 2\"}")
  assert list.length(string.split(body, "cache_control")) == 3
}

pub fn without_a_result_the_last_message_is_marked_test() -> Nil {
  let body = sent([task], True)
  assert string.contains(body, "\"content\":\"task\",\"cache_control\"")
}

fn counts(usage: String) -> domain.Cache {
  let text =
    "{\"model\":\"m\",\"choices\":[{\"message\":{\"content\":\"ok\"}}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":2"
    <> usage
    <> "}}"
  let assert Ok(read) = reply.parse(<<text:utf8>>)
  read.cache
}

pub fn a_reply_reports_the_cache_test() -> Nil {
  assert counts(
      ",\"prompt_tokens_details\":{\"cached_tokens\":6},\"cache_creation_input_tokens\":3",
    )
    == domain.Cache(read_tokens: 6, write_tokens: 3)
  use usage <- list.each([
    "",
    ",\"prompt_tokens_details\":null",
    ",\"prompt_tokens_details\":{}",
    ",\"prompt_tokens_details\":{\"cached_tokens\":null},\"cache_creation_input_tokens\":null",
    // What cannot be read does not refuse a paid reply.
    ",\"prompt_tokens_details\":{\"cached_tokens\":1.5},\"cache_creation_input_tokens\":\"3\"",
    ",\"prompt_tokens_details\":7",
    // More cached tokens than input is no price.
    ",\"prompt_tokens_details\":{\"cached_tokens\":11}",
  ])
  assert counts(usage) == domain.no_cache
}

pub fn a_stream_reports_the_cache_test() -> Nil {
  let events =
    "data: {\"model\":\"m\",\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\n"
    <> "data: {\"model\":\"m\",\"choices\":[],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":2,\"prompt_tokens_details\":{\"cached_tokens\":6}}}\n\n"
    <> "data: [DONE]\n\n"
  let #(read, _) =
    stream.push(stream.new("m", reply.byte_limit), <<events:utf8>>, 0)
  let assert Ok(#(read, _)) = stream.finish(read)
  assert read.cache == domain.Cache(read_tokens: 6, write_tokens: 0)
}

pub fn cached_tokens_have_their_own_price_and_no_hit_is_reserved_test() -> Nil {
  let assert Ok(plain) =
    domain.route(
      name: "m",
      price_version: "v",
      input_price: 1_000_000,
      output_price: 2_000_000,
      max_output_tokens: 10,
    )
  let assert Ok(route) =
    domain.caching(
      plain,
      cached_input_price: 100_000,
      cache_write_price: 1_250_000,
      hints: True,
    )
  let cache = domain.Cache(read_tokens: 800, write_tokens: 100)
  assert domain.cost_micro(route, 1000, 10, cache) == 325
  assert domain.cost_micro(plain, 1000, 10, cache) == 1020
  // A write is the dearest input, so the maximum counts every byte with it.
  let tokens = 1024 + 4
  assert domain.maximum_micro(route, "abcd", images: 0)
    == { tokens * 1_250_000 + 10 * 2_000_000 + 999_999 } / 1_000_000
}
