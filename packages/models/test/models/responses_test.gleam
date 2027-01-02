//// The Responses API of OpenAI against a server on this computer. The events
//// are those of the public reference "Responses streaming events" and of the
//// guide "Reasoning models", the items those of the "Responses" reference.

import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/string
import models/domain
import models/native_support.{type Said, Answer}

const route = "gpt-5.6"

const created =
  "{\"type\":\"response.created\",\"sequence_number\":0,\"response\":{\"id\":\"resp_1\",\"status\":\"in_progress\",\"model\":\"gpt-5.6-2026-07-01\",\"output\":[]}}"

const half_reasoning =
  "{\"type\":\"response.output_item.added\",\"sequence_number\":1,\"output_index\":0,\"item\":{\"id\":\"rs_1\",\"type\":\"reasoning\",\"summary\":[],\"encrypted_content\":\"gAA\"}}"

const reasoning =
  "{\"encrypted_content\":\"gAAAAABoISQ24\",\"id\":\"rs_1\",\"summary\":[],\"type\":\"reasoning\"}"

const message =
  "{\"id\":\"msg_1\",\"type\":\"message\",\"role\":\"assistant\",\"status\":\"completed\",\"phase\":\"commentary\",\"content\":[{\"type\":\"output_text\",\"text\":\"I look it up.\",\"annotations\":[]}]}"

const call =
  "{\"id\":\"fc_1\",\"type\":\"function_call\",\"status\":\"completed\",\"call_id\":\"call_1\",\"name\":\"weather_get\",\"arguments\":\"{\\\"city\\\": \\\"Paris\\\"}\"}"

const more =
  "{\"id\":\"fc_2\",\"type\":\"function_call\",\"status\":\"completed\",\"call_id\":\"call_2\",\"name\":\"weather_get\",\"arguments\":\"{}\"}"

const delta =
  "{\"type\":\"response.output_text.delta\",\"item_id\":\"msg_1\",\"output_index\":1,\"content_index\":0,\"delta\":\"I look it up.\",\"sequence_number\":4,\"logprobs\":[]}"

const usage =
  "\"usage\":{\"input_tokens\":1000,\"input_tokens_details\":{\"cached_tokens\":600,\"cache_write_tokens\":300},\"output_tokens\":50,\"output_tokens_details\":{\"reasoning_tokens\":40},\"total_tokens\":1050}"

fn done(item: String) -> String {
  "{\"type\":\"response.output_item.done\",\"output_index\":0,\"sequence_number\":3,\"item\":"
  <> item
  <> "}"
}

fn end(kind: String, more: String) -> String {
  "{\"type\":\"response."
  <> kind
  <> "\",\"sequence_number\":9,\"response\":{\"id\":\"resp_1\",\"status\":\""
  <> kind
  <> "\",\"model\":\"gpt-5.6-2026-07-01\","
  <> more
  <> usage
  <> "}}"
}

fn tool_reply() -> List(String) {
  [
    created,
    half_reasoning,
    done(reasoning),
    delta,
    done(message),
    done(call),
    done(more),
    end("completed", ""),
  ]
}

fn ask(reply: List(String), messages: List(String)) -> #(String, Said) {
  let seen = process.new_subject()
  let url = native_support.serve(seen, fn(_) { native_support.events(reply) })
  let provider = native_support.provider("responses", url, "sk-key", "high")
  let assert Ok(answer) =
    provider.send(native_support.request(
      native_support.joined(messages),
      route,
      None,
    ))
  #(native_support.body(seen), native_support.said(answer))
}

const fields =
  "{\"model\":\"gpt-5.6\",\"max_output_tokens\":100,\"stream\":true,\"store\":false,\"prompt_cache_key\":\""

const settings =
  "\",\"reasoning\":{\"effort\":\"high\"},\"tools\":[{\"type\":\"function\",\"name\":\"weather_get\",\"description\":\"The weather\",\"parameters\":{\"type\":\"object\"},\"strict\":false}],\"instructions\":\"You help.\",\"input\":["

fn without_key(body: String) -> #(String, String) {
  let assert Ok(#("", rest)) = string.split_once(body, fields)
  #(string.slice(rest, 0, 32), string.drop_start(rest, 32))
}

pub fn a_reply_is_read_test() -> Nil {
  let #(body, said) =
    ask(tool_reply(), [native_support.system, native_support.question])
  assert without_key(body).1
    == settings <> "{\"role\":\"user\",\"content\":\"Paris?\"}]}"
  assert said.content == "I look it up."
  assert said.calls
    == [
      #("call_1", "weather.get", "{\"city\": \"Paris\"}"),
      #("call_2", "weather.get", "{}"),
    ]
  assert !said.cut && !said.declined
}

pub fn the_next_request_returns_every_item_in_its_place_test() -> Nil {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(_) { native_support.events(tool_reply()) })
  let provider = native_support.provider("responses", url, "sk-key", "high")
  let first = [
    native_support.system,
    native_support.question,
    native_support.user("[status] 1"),
  ]
  let assert Ok(answer) =
    provider.send(native_support.request(
      native_support.joined(first),
      route,
      None,
    ))
  let key = without_key(native_support.body(seen)).0
  let history = [
    native_support.system,
    native_support.question,
    native_support.replied(native_support.said(answer)),
    native_support.result("call_1", "20 degrees"),
    native_support.result("call_2", ""),
    native_support.user("[status] 2"),
  ]
  let assert Ok(_) =
    provider.send(native_support.request(
      native_support.joined(history),
      route,
      None,
    ))
  let spoken =
    "{\"role\":\"assistant\",\"content\":\"I look it up.\",\"phase\":\"commentary\"},"
  let calls =
    "{\"type\":\"function_call\",\"call_id\":\"call_1\",\"name\":\"weather_get\",\"arguments\":\"{\\\"city\\\": \\\"Paris\\\"}\"},"
    <> "{\"type\":\"function_call\",\"call_id\":\"call_2\",\"name\":\"weather_get\",\"arguments\":\"{}\"},"
    <> "{\"type\":\"function_call_output\",\"call_id\":\"call_1\",\"output\":\"20 degrees\"},"
    <> "{\"type\":\"function_call_output\",\"call_id\":\"call_2\",\"output\":\"\"},"
  let #(same_key, body) = without_key(native_support.body(seen))
  assert same_key == key
  assert body
    == settings
    <> "{\"role\":\"user\",\"content\":\"Paris?\"},"
    <> "{\"role\":\"user\",\"content\":\"[status] 1\"},"
    <> reasoning
    <> ","
    <> spoken
    <> calls
    <> "{\"role\":\"user\",\"content\":\"[status] 2\"}]}"
  // Another model gets the words and the calls.
  let assert Ok(_) =
    provider.send(native_support.request(
      native_support.joined(history),
      "gpt-6.1-sol",
      None,
    ))
  let body = native_support.body(seen)
  assert !string.contains(body, "gAAAAABoISQ24")
  assert !string.contains(body, "[status] 1")
  assert string.contains(body, calls)
}

pub fn counts_and_the_dated_name_test() -> Nil {
  let url =
    native_support.serve(process.new_subject(), fn(_) {
      native_support.events(tool_reply())
    })
  let provider = native_support.provider("responses", url, "sk-key", "")
  let assert Ok(answer) =
    provider.send(native_support.request(native_support.question, route, None))
  assert answer.model == route
  assert answer.input_tokens == 1000 && answer.output_tokens == 50
  assert answer.cache == domain.Cache(read_tokens: 600, write_tokens: 300)
}

pub fn a_watched_reply_shows_its_text_alone_test() -> Nil {
  let shown = process.new_subject()
  let url =
    native_support.serve(process.new_subject(), fn(_) {
      native_support.events(tool_reply())
    })
  let provider = native_support.provider("responses", url, "sk-key", "")
  let assert Ok(_) =
    provider.send(native_support.request(
      native_support.question,
      route,
      Some(shown),
    ))
  assert native_support.shown(shown) == "I look it up."
}

/// An image stands in the output that shows it.
pub fn an_image_is_part_of_an_output_test() -> Nil {
  let shown =
    "{\"role\":\"tool\",\"tool_call_id\":\"call_1\",\"content\":\"A map\",\"image\":\"abc\"}"
  let #(body, _) = ask(tool_reply(), [native_support.question, shown])
  assert string.contains(
    body,
    "\"output\":[{\"type\":\"input_text\",\"text\":\"A map\"},{\"type\":\"input_image\",\"image_url\":\"data:image/png;base64,AQID\"}]",
  )
}

pub fn an_incomplete_reply_says_why_test() -> Nil {
  let incomplete = fn(reason) {
    let why = "\"incomplete_details\":{\"reason\":\"" <> reason <> "\"},"
    ask([created, delta, done(message), end("incomplete", why)], [
      native_support.question,
    ]).1
  }
  let cut = incomplete("max_output_tokens")
  assert cut.cut && cut.content == "I look it up."
  let declined = incomplete("content_filter")
  assert declined.declined && declined.content == ""
}

/// What is said on the way and the answer do not run together, and go back as
/// two messages.
pub fn two_messages_stand_apart_test() -> Nil {
  let answer =
    "{\"id\":\"msg_2\",\"type\":\"message\",\"role\":\"assistant\",\"status\":\"completed\",\"phase\":\"final_answer\",\"content\":[{\"type\":\"output_text\",\"text\":\"It is 20.\",\"annotations\":[]}]}"
  // Some gateways end every stream like that of chat completions.
  let reply = [
    created,
    done(message),
    done(answer),
    end("completed", ""),
    "[DONE]",
  ]
  let seen = process.new_subject()
  let url = native_support.serve(seen, fn(_) { native_support.events(reply) })
  let provider = native_support.provider("responses", url, "sk-key", "")
  let send = fn(messages) {
    let asked =
      native_support.request(native_support.joined(messages), route, None)
    let assert Ok(answer) = provider.send(asked)
    #(native_support.body(seen), native_support.said(answer))
  }
  let #(_, said) = send([native_support.question])
  assert said.content == "I look it up.\n\nIt is 20."
  let #(body, _) =
    send([
      native_support.question,
      native_support.replied(said),
      native_support.user("And Rome?"),
    ])
  assert string.contains(body, "\"phase\":\"commentary\"")
  assert string.contains(body, "\"phase\":\"final_answer\"")
}

/// The last event holds the items too, should one of them have been missed.
pub fn the_last_event_fills_a_gap_test() -> Nil {
  let output = "\"output\":[" <> reasoning <> "," <> message <> "],"
  let #(_, said) =
    ask([created, end("completed", output)], [native_support.question])
  assert said.content == "I look it up."
  assert string.contains(said.reasoning, "gAAAAABoISQ24")
}

pub fn a_refusal_of_the_model_is_its_answer_test() -> Nil {
  let refusal =
    "{\"id\":\"msg_1\",\"type\":\"message\",\"role\":\"assistant\",\"status\":\"completed\",\"content\":[{\"type\":\"refusal\",\"refusal\":\"I cannot help with that.\"}]}"
  let reply = [created, done(refusal), end("completed", "")]
  let #(_, said) = ask(reply, [native_support.question])
  assert said.content == "I cannot help with that." && !said.declined
}

fn failed(code: String) -> String {
  end("failed", "\"error\":{\"code\":\"" <> code <> "\",\"message\":\"No\"},")
}

pub fn a_policy_of_the_provider_is_no_answer_test() -> Nil {
  let #(_, said) =
    ask([created, failed("bio_policy")], [native_support.question])
  assert said.declined
}

fn failing(answer: native_support.Answer) -> domain.Failure {
  let url = native_support.serve(process.new_subject(), fn(_) { answer })
  let provider = native_support.provider("responses", url, "sk-key", "")
  let assert Some(failure) =
    native_support.failure(
      provider.send(native_support.request(native_support.question, route, None)),
    )
  failure
}

pub fn failures_have_their_kinds_test() -> Nil {
  let error = fn(code) {
    "{\"type\":\"error\",\"code\":\""
    <> code
    <> "\",\"message\":\"No\",\"param\":null,\"sequence_number\":1}"
  }
  let refusal = fn(code) {
    "{\"error\":{\"message\":\"No\",\"type\":\"invalid_request_error\",\"param\":\"input\",\"code\":\""
    <> code
    <> "\"}}"
  }
  assert failing(Answer(400, [], refusal("context_length_exceeded")))
    == domain.ContextOverflow
  assert failing(Answer(400, [], refusal("unsupported_parameter")))
    == domain.Refused(400, domain.NotAsked)
  assert failing(Answer(
      429,
      [#("retry-after", "3")],
      refusal("rate_limit_exceeded"),
    ))
    == domain.Refused(429, domain.AskedMs(3000))
  assert failing(
      native_support.events([created, error("context_length_exceeded")]),
    )
    == domain.ContextOverflow
  assert failing(native_support.events([created, error("server_error")]))
    == domain.Unproven(500, domain.NotAsked)
  assert failing(
      native_support.events([created, failed("rate_limit_exceeded")]),
    )
    == domain.Unproven(429, domain.NotAsked)
  assert failing(native_support.events([created, delta, done(message)]))
    == domain.Lost("connection")
  // It also comes as an object, and then not always with a code.
  let nested = fn(code) {
    "{\"type\":\"error\",\"sequence_number\":2,\"error\":{\"type\":\"server_error\",\"code\":"
    <> code
    <> ",\"message\":\"No\"}}"
  }
  assert failing(
      native_support.events([created, nested("\"context_length_exceeded\"")]),
    )
    == domain.ContextOverflow
  assert failing(native_support.events([created, nested("null")]))
    == domain.Unproven(500, domain.NotAsked)
}
