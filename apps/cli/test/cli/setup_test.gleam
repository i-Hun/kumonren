//// `kumonren setup` with a fake hub and a fake terminal.

import cli/command
import cli/exit
import cli/hub
import cli/setup/calls
import cli/setup/flow
import cli/setup/world.{
  type World, Plan, Terminal, Unlisted, Untyped, Why, World,
}
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mist

pub type Asked {
  Asked(
    method: http.Method,
    path: String,
    body: String,
    authorization: Option(String),
  )
}

fn state(connected: Bool) -> String {
  "{\"connected\":"
  <> case connected {
    True -> "true"
    False -> "false"
  }
  <> ",\"revision\":1,\"live\":true,\"key_set\":true,\"model\":{\"url\":\"https://api.openai.com/v1\",\"model\":\"old-model\"},\"chats\":[]}"
}

/// A hub that says what `check` answers and records what it is asked.
fn serve(connected: Bool, check: String) -> #(String, Subject(Asked)) {
  serve_with_langfuse(connected, check, 404, "{}")
}

pub fn serve_with_langfuse(
  connected: Bool,
  check: String,
  langfuse_status: Int,
  langfuse_answer: String,
) -> #(String, Subject(Asked)) {
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(asked) {
      let assert Ok(read) = mist.read_body(asked, 100_000)
      let assert Ok(body) = bit_array.to_string(read.body)
      process.send(
        seen,
        Asked(
          asked.method,
          asked.path,
          body,
          request.get_header(asked, "authorization") |> option.from_result,
        ),
      )
      let #(status, answer) = case asked.method, request.path_segments(asked) {
        http.Get, ["api", "v1", "setup"] -> #(200, state(connected))
        http.Post, ["api", "v1", "setup", "check"] -> #(200, check)
        http.Put, ["api", "v1", "setup", "langfuse"]
        | http.Delete, ["api", "v1", "setup", "langfuse"]
        -> #(langfuse_status, langfuse_answer)
        http.Put, ["api", "v1", "setup", _] -> #(202, "{\"revision\":1}")
        _, _ -> #(404, "{\"error\":\"not_found\"}")
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(answer)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 20_000)
  #("http://127.0.0.1:" <> int.to_string(number), seen)
}

const passed = "{\"ok\":true}"

const failed = "{\"ok\":false,\"category\":\"unauthorized\"}"

/// A terminal that types `answers` one by one and keeps what is said.
const prices = [
  #("KUMONREN_SETUP_INPUT_PRICE", "3"),
  #("KUMONREN_SETUP_OUTPUT_PRICE", "0.5"),
]

pub fn world(
  url: String,
  answers: List(String),
  environment: List(#(String, String)),
) -> #(World, Subject(String)) {
  let typed = process.new_subject()
  list.each(answers, process.send(typed, _))
  let said = process.new_subject()
  let next = fn(prompt) {
    process.send(said, prompt)
    process.receive(typed, within: 0) |> result.replace_error(Untyped)
  }
  let found =
    World(
      hub: hub.Hub(url, hub.Bearer("token")),
      terminal: Terminal(
        say: fn(text) { process.send(said, text) },
        ask: next,
        secret: fn(prompt) { next("masked: " <> prompt) },
      ),
      // A test may give prices of its own: the first of a name counts.
      environment: fn(name) {
        list.key_find(list.append(environment, prices), name)
        |> option.from_result
      },
      models: fn(_, _) { Error(Unlisted) },
      pause: fn() { Nil },
      plan: Plan(
        directory: None,
        ready: False,
        on: False,
        sign_in: fn(_, _) { Error(Why("no")) },
        mark: fn(_) { Error(Why("no")) },
        sign_out: fn(_) { Nil },
      ),
      send: fn(_) { exit.Success },
    )
  #(found, said)
}

pub fn drain(subject: Subject(value)) -> List(value) {
  case process.receive(subject, within: 0) {
    Ok(value) -> [value, ..drain(subject)]
    Error(Nil) -> []
  }
}

pub fn saves(seen: Subject(Asked)) -> List(Asked) {
  list.filter(drain(seen), fn(asked) { asked.method == http.Put })
}

fn unattended(
  provider: option.Option(command.Provider),
  model: option.Option(String),
) -> command.Wizard {
  command.Wizard(
    interactive: False,
    provider:,
    url: None,
    model:,
    chat: None,
    chat_url: None,
  )
}

pub const attended =
  command.Wizard(
    interactive: True,
    provider: None,
    url: None,
    model: None,
    chat: None,
    chat_url: None,
  )

pub fn flags_and_the_environment_connect_a_model_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let #(world, said) = world(url, [], [#("OPENAI_API_KEY", "sk-secret")])
  assert flow.run(world, unattended(Some(command.OpenAi), Some("gpt")))
    == exit.Success
  let assert [save] = saves(seen)
  assert save.path == "/api/v1/setup/model"
  assert string.contains(save.body, "sk-secret")
  assert string.contains(save.body, "\"input_price\":3000000")
  assert string.contains(save.body, "\"output_price\":500000")
  let text = string.join(drain(said), "\n")
  assert !string.contains(text, "sk-secret")
  assert string.contains(text, url <> "/app/")
}

pub fn the_price_of_a_new_model_is_never_guessed_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let #(world, said) =
    world(url, [], [
      #("KUMONREN_SETUP_KEY", "sk"),
      #("KUMONREN_SETUP_INPUT_PRICE", ""),
    ])
  assert flow.run(world, unattended(Some(command.OpenAi), Some("gpt")))
    == exit.Usage
  assert saves(seen) == []
  assert string.contains(
    string.join(drain(said), "\n"),
    "KUMONREN_SETUP_INPUT_PRICE",
  )
}

pub fn a_model_that_costs_nothing_is_said_to_count_for_no_limit_test() -> Nil {
  let note = "Spending limits count nothing for a model that costs 0."
  use #(input, output, noted) <- list.each([
    #("0", "0", True),
    #("0", "1", False),
    #("1", "0", False),
  ])
  let #(url, _) = serve(False, passed)
  let #(world, said) =
    world(url, [], [
      #("KUMONREN_SETUP_KEY", "sk"),
      #("KUMONREN_SETUP_INPUT_PRICE", input),
      #("KUMONREN_SETUP_OUTPUT_PRICE", output),
    ])
  assert flow.run(world, unattended(Some(command.OpenAi), Some("gpt")))
    == exit.Success
  assert list.contains(drain(said), note) == noted
}

pub fn a_provider_key_can_be_used_at_the_providers_https_origin_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let address = "https://API.OPENAI.COM:443/v1"
  let #(world, _) = world(url, [], [#("OPENAI_API_KEY", "sk-found")])
  let wizard =
    command.Wizard(
      ..unattended(Some(command.OpenAi), Some("gpt")),
      url: Some(address),
    )
  assert flow.run(world, wizard) == exit.Success
  let assert [save] = saves(seen)
  assert string.contains(save.body, address)
  assert string.contains(save.body, "sk-found")
}

pub fn a_provider_key_is_not_sent_to_another_host_test() -> Nil {
  rejects_provider_key("https://api.openai.com.example.test/v1")
}

pub fn a_provider_key_is_not_sent_over_plain_http_test() -> Nil {
  rejects_provider_key("http://api.openai.com/v1")
}

pub fn a_provider_key_is_not_sent_to_another_port_test() -> Nil {
  rejects_provider_key("https://api.openai.com:8443/v1")
}

fn rejects_provider_key(address: String) -> Nil {
  let #(url, seen) = serve(False, passed)
  let #(world, said) = world(url, [], [#("OPENAI_API_KEY", "sk-found")])
  let wizard =
    command.Wizard(
      ..unattended(Some(command.OpenAi), Some("gpt")),
      url: Some(address),
    )
  let code = flow.run(world, wizard)
  assert list.all(drain(seen), fn(asked) { asked.method == http.Get })
  assert code == exit.Usage
  assert string.contains(string.join(drain(said), "\n"), "KUMONREN_SETUP_KEY")
}

fn with_listing(
  world: World,
) -> #(World, Subject(#(String, List(#(String, String))))) {
  let listed = process.new_subject()
  #(
    World(..world, models: fn(address, headers) {
      process.send(listed, #(address, headers))
      Error(Unlisted)
    }),
    listed,
  )
}

pub fn an_attended_custom_host_requires_an_explicit_environment_key_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let #(world, said) =
    world(url, ["y", "gpt"], [#("OPENAI_API_KEY", "sk-found")])
  let #(world, listed) = with_listing(world)
  let wizard =
    command.Wizard(
      ..attended,
      provider: Some(command.OpenAi),
      url: Some("https://models.example.test/v1"),
    )
  let code = flow.run(world, wizard)
  assert drain(listed) == []
  assert list.all(drain(seen), fn(asked) { asked.method == http.Get })
  assert code == exit.Usage
  let text = string.join(drain(said), "\n")
  assert string.contains(text, "KUMONREN_SETUP_KEY")
  assert !string.contains(text, "Use the key found in")
  assert !string.contains(text, "Key (hidden")
}

pub fn an_explicit_environment_key_connects_a_custom_host_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let address = "https://models.example.test/v1"
  let #(world, _) =
    world(url, ["gpt", "", "", ""], [
      #("OPENAI_API_KEY", "sk-found"),
      #("KUMONREN_SETUP_KEY", "sk-explicit"),
    ])
  let #(world, listed) = with_listing(world)
  let wizard =
    command.Wizard(
      ..attended,
      provider: Some(command.OpenAi),
      url: Some(address),
    )
  assert flow.run(world, wizard) == exit.Success
  assert drain(listed)
    == [#(address, [#("authorization", "Bearer sk-explicit")])]
  let changes = list.filter(drain(seen), fn(asked) { asked.method != http.Get })
  let assert [check, save] = changes
  assert check.method == http.Post
  assert save.method == http.Put
  assert list.all(changes, fn(asked) {
    string.contains(asked.body, address)
    && string.contains(asked.body, "sk-explicit")
    && !string.contains(asked.body, "sk-found")
  })
}

pub fn a_found_key_needs_a_named_provider_without_a_terminal_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let #(world, _) = world(url, [], [#("OPENAI_API_KEY", "sk-secret")])
  assert flow.run(world, unattended(None, None)) == exit.Usage
  assert saves(seen) == []
}

pub fn a_failed_check_replaces_nothing_test() -> Nil {
  let #(url, seen) = serve(True, failed)
  let #(world, said) = world(url, [], [#("KUMONREN_SETUP_KEY", "bad")])
  assert flow.run(world, unattended(Some(command.OpenAi), Some("gpt")))
    == exit.Refused
  assert saves(seen) == []
  assert string.contains(string.join(drain(said), "\n"), "refused the key")
}

pub fn a_found_key_is_not_used_after_a_no_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  // Choose OpenAI, refuse the found key, type another one and a model.
  let #(world, said) =
    world(url, ["1", "n", "sk-typed", "gpt", "", "", ""], [
      #("OPENAI_API_KEY", "sk-found"),
    ])
  let #(world, listed) = with_listing(world)
  assert flow.run(world, attended) == exit.Success
  let assert Ok(#(_, headers)) =
    list.find(drain(listed), fn(listing) {
      listing.0 == "https://api.openai.com/v1"
    })
  assert headers == [#("authorization", "Bearer sk-typed")]
  let changes = list.filter(drain(seen), fn(asked) { asked.method != http.Get })
  let assert [check, save] = changes
  assert check.method == http.Post
  assert save.method == http.Put
  assert list.all(changes, fn(asked) {
    string.contains(asked.body, "sk-typed")
    && !string.contains(asked.body, "sk-found")
  })
  let assert Ok(question) =
    list.find(drain(said), string.starts_with(_, "Use the key found in"))
  assert string.contains(question, "OPENAI_API_KEY")
  assert string.contains(question, "https://api.openai.com/v1")
}

pub fn a_failed_check_may_be_skipped_test() -> Nil {
  let #(url, seen) = serve(False, failed)
  let #(world, _) = world(url, ["1", "sk", "gpt", "s", "", ""], [])
  assert flow.run(world, attended) == exit.Success
  assert saves(seen) == []
}

pub fn ollama_is_probed_here_and_given_to_the_hub_by_name_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let #(world, _) = world(url, [], [])
  let world =
    World(..world, models: fn(address, _) {
      case address {
        "http://127.0.0.1:11434/v1" -> Ok(["llama"])
        _ -> Error(Unlisted)
      }
    })
  assert flow.run(world, unattended(Some(command.Ollama), Some("llama")))
    == exit.Success
  let assert [save] = saves(seen)
  assert string.contains(save.body, "http://host.docker.internal:11434/v1")
}

pub fn a_chat_is_connected_from_the_environment_test() -> Nil {
  let #(url, seen) = serve(True, passed)
  let #(world, said) =
    world(url, [], [#("KUMONREN_TELEGRAM_TOKEN", "tg-secret")])
  let wizard =
    command.Wizard(..unattended(None, None), chat: Some(command.Telegram))
  assert flow.run(world, wizard) == exit.Success
  let assert [save] = saves(seen)
  assert save.path == "/api/v1/setup/chat"
  assert string.contains(save.body, "tg-secret")
  assert !string.contains(string.join(drain(said), "\n"), "tg-secret")
}

pub fn a_plan_is_signed_in_and_left_to_the_host_script_test() -> Nil {
  let #(url, seen) = serve(False, passed)
  let #(world, _) = world(url, [], [])
  let marked = process.new_subject()
  let world =
    World(
      ..world,
      plan: Plan(
        ..world.plan,
        directory: Some("/chatgpt"),
        sign_in: fn(_, _) { Ok(Nil) },
        mark: fn(request) {
          process.send(marked, request)
          Ok(Nil)
        },
      ),
    )
  assert flow.run(world, unattended(Some(command.ChatgptPlan), Some("gpt")))
    == exit.Success
  assert drain(marked) == ["model=gpt\n"]
  assert saves(seen) == []
}

/// The command and the hub are not always updated at once.
pub fn the_chats_of_a_hub_of_either_version_are_read_test() -> Nil {
  let of = fn(chats) {
    let assert Ok(found) =
      json.parse(
        "{\"connected\":true,\"revision\":1,\"live\":true,\"model\":{\"url\":\"u\",\"model\":\"m\"},"
          <> chats
          <> "}",
        calls.state(),
      )
    found.chats
  }
  assert of("\"chat\":{\"kind\":\"slack\"}") == ["slack"]
  assert of("\"chat\":{\"kind\":\"none\"}") == []
  assert of("\"chats\":[{\"kind\":\"slack\"},{\"kind\":\"telegram\"}]")
    == ["slack", "telegram"]
}
