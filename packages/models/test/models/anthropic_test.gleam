//// The Messages API of Anthropic against a server on this computer. The events
//// are those of the public pages "Streaming messages", "Block fields" of
//// thinking, "Refusals and fallback" and "Claude API errors".

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import model_providers
import models/domain
import models/input
import models/native_support.{type Said, Answer}
import models/ports
import models/providers/domain as providers_domain

const route = "claude-opus-5-6"

const start =
  "{\"type\":\"message_start\",\"message\":{\"id\":\"msg_01\",\"type\":\"message\",\"role\":\"assistant\",\"model\":\"claude-opus-5-6\",\"content\":[],\"stop_reason\":null,\"stop_sequence\":null,\"usage\":{\"input_tokens\":25,\"cache_creation_input_tokens\":300,\"cache_read_input_tokens\":2000,\"output_tokens\":3}}}"

const thinking = [
  "{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\",\"thinking\":\"\",\"signature\":\"\"}}",
  "{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"\"}}",
  "{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"signature_delta\",\"signature\":\"EqQBCg==\"}}",
  "{\"type\":\"content_block_stop\",\"index\":0}",
]

const redacted =
  "{\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"redacted_thinking\",\"data\":\"EmwKAh\"}}"

const text = [
  "{\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
  "{\"type\":\"ping\"}",
  "{\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"text_delta\",\"text\":\"I look\"}}",
  "{\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"text_delta\",\"text\":\" it up.\"}}",
  "{\"type\":\"content_block_stop\",\"index\":2}",
]

const calls = [
  "{\"type\":\"content_block_start\",\"index\":3,\"content_block\":{\"type\":\"tool_use\",\"id\":\"toolu_01\",\"name\":\"weather_get\",\"input\":{}}}",
  "{\"type\":\"content_block_delta\",\"index\":3,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"\"}}",
  "{\"type\":\"content_block_delta\",\"index\":3,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"city\\\":\"}}",
  "{\"type\":\"content_block_delta\",\"index\":3,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\" \\\"Paris\\\"}\"}}",
  "{\"type\":\"content_block_stop\",\"index\":3}",
  "{\"type\":\"content_block_start\",\"index\":4,\"content_block\":{\"type\":\"tool_use\",\"id\":\"toolu_02\",\"name\":\"weather_get\",\"input\":{}}}",
  "{\"type\":\"content_block_stop\",\"index\":4}",
]

fn end(reason: String) -> List(String) {
  [
    "{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\""
      <> reason
      <> "\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":89}}",
    "{\"type\":\"message_stop\"}",
  ]
}

fn tool_reply() -> List(String) {
  list.flatten([[start], thinking, [redacted], text, calls, end("tool_use")])
}

fn ask(
  reply: List(String),
  messages: List(String),
) -> #(ports.Provider, String, Said) {
  let seen = process.new_subject()
  let url = native_support.serve(seen, fn(_) { native_support.events(reply) })
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let assert Ok(answer) =
    provider.send(native_support.request(
      native_support.joined(messages),
      route,
      None,
    ))
  #(provider, native_support.body(seen), native_support.said(answer))
}

/// What the second request of a tool turn sends, when its history is this.
fn second(
  history: fn(Said) -> List(String),
  key: String,
  route: String,
) -> String {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(_) { native_support.events(tool_reply()) })
  let first = [
    native_support.system,
    native_support.question,
    native_support.user("[status] 1"),
  ]
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let assert Ok(answer) =
    provider.send(native_support.request(
      native_support.joined(first),
      "claude-opus-5-6",
      None,
    ))
  let _ = native_support.body(seen)
  let provider = native_support.provider("anthropic", url, key, "")
  let assert Ok(_) =
    provider.send(native_support.request(
      native_support.joined(history(native_support.said(answer))),
      route,
      None,
    ))
  native_support.body(seen)
}

const tools =
  "\"tools\":[{\"name\":\"weather_get\",\"input_schema\":{\"type\":\"object\"},\"description\":\"The weather\"}]"

const marked_system =
  "\"system\":[{\"type\":\"text\",\"text\":\"You help.\",\"cache_control\":{\"type\":\"ephemeral\"}}]"

const thought =
  "{\"signature\":\"EqQBCg==\",\"thinking\":\"\",\"type\":\"thinking\"},{\"data\":\"EmwKAh\",\"type\":\"redacted_thinking\"},"

const spoken =
  "{\"type\":\"text\",\"text\":\"I look it up.\"},{\"type\":\"tool_use\",\"id\":\"toolu_01\",\"name\":\"weather_get\",\"input\":{\"city\":\"Paris\"}},{\"type\":\"tool_use\",\"id\":\"toolu_02\",\"name\":\"weather_get\",\"input\":{}}"

pub fn a_reply_is_read_and_the_first_request_is_marked_test() -> Nil {
  let #(_, body, said) =
    ask(tool_reply(), [native_support.system, native_support.question])
  assert body
    == "{\"model\":\"claude-opus-5-6\",\"max_tokens\":100,\"stream\":true,"
    <> tools
    <> ","
    <> marked_system
    <> ",\"messages\":[{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"Paris?\",\"cache_control\":{\"type\":\"ephemeral\"}}]}]}"
  assert said.content == "I look it up."
  assert said.calls
    == [
      #("toolu_01", "weather.get", "{\"city\": \"Paris\"}"),
      #("toolu_02", "weather.get", "{}"),
    ]
  assert !said.cut && !said.declined
}

pub fn the_next_request_returns_the_reasoning_in_its_place_test() -> Nil {
  let history = fn(said) {
    [
      native_support.system,
      native_support.question,
      native_support.replied(said),
      native_support.result("toolu_01", "20 degrees"),
      native_support.result("toolu_02", ""),
      native_support.user("[status] 2"),
    ]
  }
  // The status line of the first request stands where the model read it.
  assert second(history, "sk-ant", route)
    == "{\"model\":\"claude-opus-5-6\",\"max_tokens\":100,\"stream\":true,"
    <> tools
    <> ","
    <> marked_system
    <> ",\"messages\":["
    <> "{\"role\":\"user\",\"content\":[{\"type\":\"text\",\"text\":\"Paris?\"},{\"type\":\"text\",\"text\":\"[status] 1\"}]},"
    <> "{\"role\":\"assistant\",\"content\":["
    <> thought
    <> spoken
    <> "]},"
    <> "{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"toolu_01\",\"content\":\"20 degrees\"},"
    <> "{\"type\":\"tool_result\",\"tool_use_id\":\"toolu_02\",\"cache_control\":{\"type\":\"ephemeral\"}},"
    <> "{\"type\":\"text\",\"text\":\"[status] 2\"}]}]}"
}

pub fn reasoning_goes_only_to_its_model_and_account_test() -> Nil {
  let history = fn(said) {
    [
      native_support.system,
      native_support.question,
      native_support.replied(said),
      native_support.result("toolu_01", "20 degrees"),
      native_support.result("toolu_02", ""),
    ]
  }
  use #(key, model) <- list.each([
    #("sk-other", route),
    #("sk-ant", "claude-sonnet-5-6"),
  ])
  let body = second(history, key, model)
  assert !string.contains(body, "thinking")
  assert !string.contains(body, "kept:")
  assert !string.contains(body, "[status] 1")
  assert string.contains(body, spoken)
}

pub fn reasoning_behind_changed_history_is_left_out_test() -> Nil {
  let history = fn(said) {
    [
      native_support.system,
      native_support.user("Paris or Rome?"),
      native_support.replied(said),
      native_support.result("toolu_01", "20 degrees"),
      native_support.result("toolu_02", ""),
    ]
  }
  let body = second(history, "sk-ant", route)
  assert !string.contains(body, "EqQBCg==")
  assert !string.contains(body, "EmwKAh")
  assert string.contains(body, spoken)
}

/// Two replies: a change between them costs the second one its reasoning, and
/// what is written after the change is kept again.
pub fn a_change_costs_only_the_reasoning_behind_it_test() -> Nil {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(_) { native_support.events(tool_reply()) })
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let send = fn(messages) {
    let assert Ok(answer) =
      provider.send(native_support.request(
        native_support.joined(messages),
        route,
        None,
      ))
    #(
      native_support.body(seen) |> string.split("EqQBCg==") |> list.length,
      native_support.replied(native_support.said(answer)),
    )
  }
  let results = fn(text) {
    [
      native_support.result("toolu_01", text),
      native_support.result("toolu_02", "x"),
    ]
  }
  let assert #(1, first) =
    send([native_support.system, native_support.question])
  let before = [native_support.system, native_support.question, first]
  let assert #(2, next) = send(list.append(before, results("long")))
  let changed = list.flatten([before, results("short"), [next], results("b")])
  let assert #(2, last) = send(changed)
  let assert #(3, _) = send(list.flatten([changed, [last], results("c")]))
  Nil
}

pub fn chat_completions_never_get_what_was_kept_test() -> Nil {
  let #(_, _, said) =
    ask(tool_reply(), [native_support.system, native_support.question])
  let seen = process.new_subject()
  let url = native_support.serve(seen, fn(_) { Answer(401, [], "") })
  let provider = native_support.provider("chat", url, "sk", "")
  let assert Error(_) =
    provider.send(native_support.request(
      native_support.joined([
        native_support.system,
        native_support.question,
        native_support.replied(said),
        native_support.result("toolu_01", "20"),
      ]),
      route,
      None,
    ))
  let body = native_support.body(seen)
  assert !string.contains(body, "reasoning_content")
  assert !string.contains(body, "EqQBCg==")
}

pub fn cached_tokens_are_part_of_the_input_test() -> Nil {
  let url =
    native_support.serve(process.new_subject(), fn(_) {
      native_support.events(tool_reply())
    })
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let assert Ok(answer) =
    provider.send(native_support.request(native_support.question, route, None))
  assert answer.input_tokens == 2325
  assert answer.output_tokens == 89
  assert answer.cache == domain.Cache(read_tokens: 2000, write_tokens: 300)
}

pub fn the_key_and_the_version_travel_in_headers_test() -> Nil {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(_) { native_support.events(tool_reply()) })
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let assert Ok(_) =
    provider.send(native_support.request(native_support.question, route, None))
  let assert Ok(seen) = process.receive(seen, within: 1000)
  assert seen.path == "/v1/messages"
  assert list.key_find(seen.headers, "x-api-key") == Ok("sk-ant")
  assert list.key_find(seen.headers, "anthropic-version") == Ok("2026-10-21")
  assert list.key_find(seen.headers, "authorization") == Error(Nil)
}

pub fn a_watched_reply_shows_its_text_alone_test() -> Nil {
  let shown = process.new_subject()
  let url =
    native_support.serve(process.new_subject(), fn(_) {
      native_support.events(tool_reply())
    })
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let assert Ok(_) =
    provider.send(native_support.request(
      native_support.question,
      route,
      Some(shown),
    ))
  assert native_support.shown(shown) == "I look it up."
  // Nor is the text of another model shown.
  let assert Ok(answer) =
    provider.send(native_support.request(
      native_support.question,
      "claude-haiku-5-5",
      Some(shown),
    ))
  assert answer.model == "claude-opus-5-6"
  assert native_support.shown(shown) == ""
}

pub fn a_dated_name_is_the_model_that_was_asked_test() -> Nil {
  let named = fn(name) {
    let reply =
      list.map(tool_reply(), string.replace(_, "claude-opus-5-6", name))
    let url =
      native_support.serve(process.new_subject(), fn(_) {
        native_support.events(reply)
      })
    let provider = native_support.provider("anthropic", url, "sk-ant", "")
    let assert Ok(answer) =
      provider.send(native_support.request(native_support.question, route, None))
    answer.model
  }
  assert named("claude-opus-5-6-20261001") == route
  assert named("claude-opus-5-6-fast") == "claude-opus-5-6-fast"
}

pub fn an_image_stands_in_the_result_that_shows_it_test() -> Nil {
  let shown =
    "{\"role\":\"tool\",\"tool_call_id\":\"toolu_01\",\"content\":\"A map\",\"image\":\"abc\"}"
  let #(_, body, _) = ask(tool_reply(), [native_support.question, shown])
  assert string.contains(
    body,
    "{\"type\":\"tool_result\",\"tool_use_id\":\"toolu_01\",\"content\":[{\"type\":\"text\",\"text\":\"A map\"},{\"type\":\"image\",\"source\":{\"type\":\"base64\",\"media_type\":\"image/png\",\"data\":\"AQID\"}}],\"cache_control\":{\"type\":\"ephemeral\"}}",
  )
}

/// Another model wrote these ids and arguments, and a handoff may begin with a
/// reply.
pub fn replies_of_other_models_fit_the_format_test() -> Nil {
  let history = [
    "{\"role\":\"assistant\",\"content\":\" \",\"reasoning_content\":\"plain\",\"tool_calls\":[{\"id\":\"call:1\",\"type\":\"function\",\"function\":{\"name\":\"a.b\",\"arguments\":\"{\\\"x\\\":\"}}]}",
    native_support.result("call:1", "no JSON"),
  ]
  let #(_, body, _) = ask(tool_reply(), history)
  let assert [_, id, ..] = string.split(body, "\"tool_use\",\"id\":\"")
  let assert Ok(#(id, rest)) = string.split_once(id, "\"")
  assert string.length(id) == 40
  assert string.contains(rest, "\"tool_use_id\":\"" <> id <> "\"")
  assert string.contains(rest, "\"input\":{\"INVALID_JSON\":\"{\\\"x\\\":\"}")
  assert string.contains(
    body,
    "\"messages\":[{\"role\":\"user\",\"content\":[{\"type\":\"text\",",
  )
  assert !string.contains(body, "plain")
}

pub fn the_effort_has_a_field_of_its_own_test() -> Nil {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(_) { native_support.events(tool_reply()) })
  use #(word, sent) <- list.each([#("xhigh", "xhigh"), #("minimal", "low")])
  let provider = native_support.provider("anthropic", url, "sk-ant", word)
  let assert Ok(_) =
    provider.send(native_support.request(native_support.question, route, None))
  assert string.contains(
    native_support.body(seen),
    "\"thinking\":{\"type\":\"adaptive\"},\"output_config\":{\"effort\":\""
      <> sent
      <> "\"}",
  )
  let assert Some(format) = model_providers.named_format("anthropic", url)
  let assert Error(providers_domain.Invalid("effort")) =
    model_providers.at(
      url:,
      format:,
      key: "sk-ant",
      timeout_ms: 5000,
      effort: "a lot",
      plan: [],
    )
  Nil
}

/// Models up to 4.5 refuse the field. `none` only asks for little.
pub fn not_every_model_takes_every_effort_test() -> Nil {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(_) { native_support.events(tool_reply()) })
  let sent = fn(word, route) {
    let provider = native_support.provider("anthropic", url, "sk-ant", word)
    let assert Ok(_) =
      provider.send(native_support.request(native_support.question, route, None))
    native_support.body(seen)
  }
  let old = sent("low", "claude-haiku-4-5")
  assert !string.contains(old, "thinking") && !string.contains(old, "effort")
  let none = sent("none", route)
  assert !string.contains(none, "thinking")
  assert string.contains(none, "\"output_config\":{\"effort\":\"low\"}")
}

/// A key of another organisation cannot read the signature. The request goes
/// again without it, and the conversation goes on.
pub fn reasoning_that_is_refused_is_left_out_test() -> Nil {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(body) {
      case string.contains(body, "EqQBCg==") {
        True ->
          Answer(
            400,
            [],
            error("invalid_request_error", "Invalid signature in thinking"),
          )
        False -> native_support.events(tool_reply())
      }
    })
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let send = fn(messages) {
    let assert Ok(answer) =
      provider.send(native_support.request(
        native_support.joined(messages),
        route,
        None,
      ))
    native_support.said(answer)
  }
  let said = send([native_support.question])
  let _ = native_support.body(seen)
  let _ =
    send([
      native_support.question,
      native_support.replied(said),
      native_support.result("toolu_01", "20 degrees"),
      native_support.result("toolu_02", "x"),
    ])
  assert string.contains(native_support.body(seen), "EqQBCg==")
  let again = native_support.body(seen)
  assert !string.contains(again, "thinking") && string.contains(again, spoken)
}

/// No reply may end in the middle of thinking when it goes back.
pub fn a_reply_of_thoughts_alone_is_left_out_test() -> Nil {
  let only = list.flatten([[start], thinking, end("end_turn")])
  let #(_, _, said) = ask(only, [native_support.question])
  assert string.contains(said.reasoning, "EqQBCg==")
  let history = [
    native_support.question,
    native_support.replied(said),
    native_support.user("Go on"),
  ]
  let #(_, body, _) = ask(tool_reply(), history)
  assert !string.contains(body, "assistant")
}

/// One tool with a choice at the top of its schema would block all the others.
pub fn a_schema_has_a_type_and_no_choice_at_its_top_test() -> Nil {
  let seen = process.new_subject()
  let url =
    native_support.serve(seen, fn(_) { native_support.events(tool_reply()) })
  let text =
    "{\"messages\":["
    <> native_support.question
    <> "],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"find\",\"description\":\"Finds.\",\"parameters\":{\"anyOf\":[{\"required\":[\"a\"]},{\"required\":[\"b\"]}],\"properties\":{\"a\":{},\"b\":{}}}}}]}"
  let assert Ok(input) = input.parse(text)
  let asked = native_support.request(native_support.question, route, None)
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let _ = provider.send(ports.Request(..asked, input:))
  assert string.contains(
    native_support.body(seen),
    "{\"name\":\"find\",\"input_schema\":{\"properties\":{\"a\":{},\"b\":{}},\"type\":\"object\"},\"description\":\"Finds. The arguments must also fit {\\\"anyOf\\\":[{\\\"required\\\":[\\\"a\\\"]},{\\\"required\\\":[\\\"b\\\"]}]}\"}",
  )
}

pub fn a_cut_reply_keeps_no_unfinished_reasoning_test() -> Nil {
  let cut = list.flatten([[start], list.take(thinking, 2), end("max_tokens")])
  let #(_, _, said) = ask(cut, [native_support.question])
  assert said.cut && said.content == ""
  assert !string.contains(said.reasoning, "thinking")
  let full = list.flatten([[start], text, end("model_context_window_exceeded")])
  let #(_, _, said) = ask(full, [native_support.question])
  assert said.cut && said.content == "I look it up."
}

pub fn a_refusal_is_no_answer_test() -> Nil {
  let refused = list.flatten([[start], text, end("refusal")])
  let #(_, _, said) = ask(refused, [native_support.question])
  assert said.declined && said.content == "" && said.calls == []
}

fn failing(answer: native_support.Answer) -> domain.Failure {
  let url = native_support.serve(process.new_subject(), fn(_) { answer })
  let provider = native_support.provider("anthropic", url, "sk-ant", "")
  let assert Some(failure) =
    native_support.failure(
      provider.send(native_support.request(native_support.question, route, None)),
    )
  failure
}

fn error(kind: String, message: String) -> String {
  "{\"type\":\"error\",\"error\":{\"type\":\""
  <> kind
  <> "\",\"message\":\""
  <> message
  <> "\"},\"request_id\":\"req_011CSHoEeqs5C35K2UUqR7Fy\"}"
}

pub fn refusals_have_their_kinds_test() -> Nil {
  let too_long = "prompt is too long: 215000 tokens > 200000 maximum"
  let wait = [#("retry-after", "7")]
  assert failing(Answer(529, [], error("overloaded_error", "Overloaded")))
    == domain.Refused(529, domain.NotAsked)
  assert failing(Answer(429, wait, error("rate_limit_error", "Slow down")))
    == domain.Refused(429, domain.AskedMs(7000))
  assert failing(Answer(400, [], error("invalid_request_error", too_long)))
    == domain.ContextOverflow
  assert failing(Answer(400, [], error("invalid_request_error", "No tools")))
    == domain.Refused(400, domain.NotAsked)
  // More than a refusal proves nothing.
  assert failing(Answer(529, [], "{\"type\":\"error\",\"content\":[]}"))
    == domain.Unproven(529, domain.NotAsked)
}

pub fn a_stream_that_breaks_is_no_answer_test() -> Nil {
  let overloaded =
    "{\"type\": \"error\", \"error\": {\"type\": \"overloaded_error\", \"message\": \"Overloaded\"}}"
  assert failing(native_support.events([start, overloaded]))
    == domain.Unproven(529, domain.NotAsked)
  assert failing(native_support.events([start, ..text]))
    == domain.Lost("connection")
  assert failing(native_support.events([start, "{"]))
    == domain.Lost("invalid_reply")
  assert failing(Answer(200, [#("content-type", "application/json")], "{}"))
    == domain.Lost("invalid_reply")
}
