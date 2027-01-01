//// Old collectors queued input before personal written agents were isolated.

import exception
import gleam/erlang/process
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/access
import hub/agent_support
import hub/api_session_support as browser
import hub/context.{type Context}
import hub/support
import hub/wiki_collector
import hub/wiki_queue_support as queue
import models
import skill_hub
import wiki
import wiki_collection
import wiki_page

const named_text = "Orion has a private deadline on Friday."

const default_text = "Atlas ships on Monday."

const before_choice = "Luna ships in October."

const published_text = "Orion shipped last March."

pub fn only_default_evidence_reaches_the_model_after_upgrade_test() -> Nil {
  use db <- support.with_database
  queue.only_this_test(db)
  let calls = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(calls, request.input)
      Ok(answer(request))
    })
  let #(hub, user, person) =
    browser.company(support.hub(db, Some(provider)), "Private reader")
  let scope = "personal/" <> person
  let assert Ok(Nil) = wiki.switch(db, "installation", True)
  let assert Ok(Nil) = wiki.switch(db, scope, True)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = wiki.switch(db, scope, False)
    let assert Ok(Nil) = wiki.switch(db, "installation", False)
    Nil
  })

  let agent = support.fresh("writer")
  agent_support.publish(db, scope, agent, 1, "", "Keep this work separate.")
  let address = "person/" <> person <> "/" <> agent
  let name = support.fresh("legacy-named")
  let session = say(hub, user, person, name, named_text, Some(address))
  // Simulate an older writer that sent the original input to the collector.
  let assert Ok(Nil) =
    wiki_collection.message(db, person, session, name, 1, named_text)
  let assert Ok(Some(legacy)) = wiki_collection.claim(db)
  let assert Ok(Nil) = wiki_collection.release(db, legacy)
  let page = wiki.Subject(scope, wiki_page.Project, "", "Orion")
  let assert Ok(True) =
    wiki.collect(db, page, published_text, legacy.source, "deadline")
  let _ = say(hub, user, person, support.fresh("default"), default_text, None)
  let late =
    say(hub, user, person, support.fresh("late-choice"), before_choice, None)
  let assert Ok(True) = skill_hub.choose_agent(db, late, scope, agent)

  assert wiki_collector.pass(hub) == Ok(0)
  assert wiki_collector.pass(hub) == Ok(1)
  assert wiki_collector.pass(hub) == Ok(1)
  assert wiki_collection.claim(db) == Ok(None)
  let assert Ok(first) = process.receive(calls, within: 1000)
  let assert Ok(second) = process.receive(calls, within: 1000)
  assert string.contains(first, default_text)
  assert string.contains(second, before_choice)
  assert process.receive(calls, within: 0) == Error(Nil)
  let assert Ok([head]) =
    wiki.pages(db, [scope], wiki_page.EverySection, "Orion", 5)
  let assert Ok(saved) = wiki.read(db, head.id, [scope], wiki_page.EverySection)
  let assert [revision, ..] = saved.history
  let assert [old] = revision.statements
  assert old.text == published_text
}

fn say(
  hub: Context,
  user: browser.Browser,
  person: String,
  name: String,
  text: String,
  agent: Option(String),
) -> String {
  let agent = case agent {
    Some(agent) -> [#("agent", json.string(agent))]
    None -> []
  }
  let request =
    support.post("/api/v1/sessions/" <> name <> "/messages", "", "write", [
      #("text", json.string(text)),
      ..agent
    ])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
  let assert #(202, _) = support.send(hub, request)
  let assert Ok(session) = access.existing_conversation(hub, person, name)
  session
}

fn answer(request: models.Request) -> models.Answer {
  let #(title, text) = case
    string.contains(request.input, named_text),
    string.contains(request.input, default_text)
  {
    True, _ -> #("Orion", named_text)
    False, True -> #("Atlas", default_text)
    False, False -> #("Luna", before_choice)
  }
  let fact =
    json.object([
      #("kind", json.string("project")),
      #("title", json.string(title)),
      #("text", json.string(text)),
      #("topic", json.string("deadline")),
    ])
  let content = json.object([#("facts", json.preprocessed_array([fact]))])
  let output =
    json.object([
      #("content", json.string(json.to_string(content))),
      #("tool_calls", json.preprocessed_array([])),
    ])
  models.Answer(
    model: request.route,
    output: json.to_string(output),
    input_tokens: 81,
    output_tokens: 20,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  )
}
