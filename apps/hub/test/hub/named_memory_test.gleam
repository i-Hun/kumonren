//// Written personal agents answer real claims and keep memory across chats.

import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_support
import hub/api_session_support as browser
import hub/delegation_support as split
import hub/key_support
import hub/named_memory_support as named
import hub/question_support
import hub/skill_support
import hub/split_parts
import hub/support.{Turn}
import instructions
import memory
import people

pub fn personal_agents_keep_separate_memories_across_conversations_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let writes = [
    support.fresh("atlas"),
    support.fresh("beacon"),
    support.fresh("base"),
  ]
  let assert [atlas, beacon, base] = writes
  let names = [support.fresh("agent"), support.fresh("agent")]
  let skills = [
    support.fresh("skill"),
    support.fresh("skill"),
    support.fresh("skill"),
  ]
  let assert [first, second] = names
  let assert [one, two, three] = skills
  list.each(skills, fn(skill) {
    skill_support.published_by_others(database, named.scope, skill)
  })
  let assert Ok(previous) =
    instructions.recent(database, person: people.local_user.id)
  let seen = case previous {
    [current, ..] -> current.number
    [] -> 0
  }
  let assert Ok(Nil) =
    instructions.write(
      database,
      person: people.local_user.id,
      text: "Default instructions.",
      seen:,
    )
  let publish = fn(name, skill, version, text) {
    agent_support.publish(
      database,
      named.scope,
      name,
      version,
      "tools: [recall, remember]\nskills: ["
        <> named.scope
        <> "/"
        <> skill
        <> "]\n",
      text,
    )
  }
  publish(first, one, 1, "Atlas instructions.")
  publish(second, two, 1, "Beacon instructions.")
  let talks = [Some(first), Some(second), None]
  let cases = [
    #(Some(first), atlas, [one]),
    #(Some(second), beacon, [two]),
    #(None, base, [one, two, three]),
  ]
  list.each(cases, fn(example) {
    let #(agent, fact, allowed) = example
    let #(turn, claim) = named.start(context, agent)
    case agent {
      None -> {
        assert support.text_of(claim, "own_instructions")
          == "Default instructions."
      }
      Some(name) -> {
        let expected = case name == first {
          True -> "Atlas instructions."
          False -> "Beacon instructions."
        }
        assert json.parse(
            claim,
            decode.at(["agent", "instructions"], decode.string),
          )
          == Ok(expected)
        assert support.text_of(claim, "own_instructions") == ""
      }
    }
    let assert #(200, shown) =
      support.call(context, turn, turn.token, "skills", "skills", [
        #("action", json.string("list")),
      ])
    list.each(skills, fn(skill) {
      assert string.contains(shown, skill) == list.contains(allowed, skill)
    })
    question_support.person_is_asked(context, turn)
    assert string.starts_with(
      named.call(context, turn, "remember", "text", fact),
      "remembered, id: ",
    )
    named.finish(context, turn)
  })
  publish(first, one, 2, "Atlas revised instructions.")
  let query = string.join(writes, " ")
  list.each(
    list.zip([Some(first), ..talks], [atlas, atlas, beacon, base]),
    fn(example) {
      let #(agent, own) = example
      let #(turn, claim) = named.start(context, agent)
      case agent {
        Some(name) if name == first -> {
          assert json.parse(
              claim,
              decode.at(["agent", "instructions"], decode.string),
            )
            == Ok("Atlas revised instructions.")
        }
        _ -> Nil
      }
      let found = named.call(context, turn, "recall", "query", query)
      assert string.contains(found, own)
      list.each(list.filter(writes, fn(fact) { fact != own }), fn(other) {
        assert !string.contains(found, other)
      })
      named.finish(context, turn)
    },
  )
}

pub fn an_inheriting_split_executor_recalls_only_its_named_agent_test() -> Nil {
  use database <- support.with_database
  let context = support.with_sandboxes(support.hub(database, None))
  support.drain(context)
  let name = support.fresh("agent")
  agent_support.publish(
    database,
    named.scope,
    name,
    1,
    "tools: [sandbox, split_task, recall, remember]\n",
    "Scope for the lead and its parts.",
  )
  let #(lead, claim) = named.start(context, Some(name))
  question_support.person_is_asked(context, lead)
  let term = support.fresh("split-fact")
  let own = term <> " from the named agent"
  let default = term <> " from the default agent"
  let _ = named.remember(context, lead, own)
  let assert Ok(memory.Applied) =
    memory.add(
      memory.postgres(database),
      person: "local",
      record_id: support.fresh("record"),
      text: default,
    )
  let part = split.part(support.fresh("Child"), "")
  split.splits(context, lead, [part])
  let #(executor, _) = split.take(context, part.title)
  let found = named.call(context, executor, "recall", "query", term)
  assert string.contains(found, own)
  assert !string.contains(found, default)
  assert named.tool_call(context, executor, "remember", "text", own)
    == #(403, "{\"error\":\"tool_denied\"}")
  named.finish(context, executor)
  split_parts.pass(context)
  let #(resumed, _) = split.take(context, support.text_of(claim, "question"))
  named.finish(context, resumed)
}

pub fn a_named_agent_cannot_be_swapped_into_or_out_of_a_transcript_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = named.publish(context)
  let identity = "person/local/" <> name
  let old = support.fresh("default-chat")
  let #(key, claim) = support.open_and_claim(context, old)
  named.finish(
    context,
    Turn(
      support.text_of(claim, "turn_id"),
      support.text_of(claim, "token"),
      key,
    ),
  )
  let text = support.fresh("next")
  assert agent_support.say(context, old, text, identity)
    == #(409, "{\"error\":\"other_agent\"}")
  assert named.api(context, Put, "/sessions/" <> old <> "/settings", [
      #("agent", json.string(identity)),
    ])
    == #(409, "{\"error\":\"other_agent\"}")
  assert agent_support.say(
      context,
      support.fresh("invalid"),
      text,
      "person/other/" <> name,
    ).0
    == 404

  let user = browser.sign_in(context)
  let session = support.fresh("branch-named")
  let path = "/api/v1/sessions/" <> session
  let question = support.fresh("opening")
  let send = fn(path, key, body) {
    support.post(path, "", key, body)
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
    |> support.send(context, _)
  }
  let assert #(202, _) =
    send(path <> "/messages", "open", [
      #("text", json.string(question)),
      #("agent", json.string(identity)),
    ])
  let #(turn, _) = agent_support.claimed(context, question)
  question_support.person_is_asked(context, turn)
  let fact = support.fresh("private-fact")
  let _ = named.remember(context, turn, fact)
  let assert #(201, branch) =
    send(path <> "/branch", "branch", [
      #("sequence", json.int(1)),
      #("from", json.string("user")),
    ])
  named.finish(context, turn)
  assert named.api(context, Put, "/sessions/" <> session <> "/settings", [
      #("agent", json.null()),
    ])
    == #(409, "{\"error\":\"other_agent\"}")
  let destination = "/api/v1/sessions/" <> support.text_of(branch, "name")
  let assert #(200, selected) =
    support.send(context, browser.ask(user, Get, destination))
  assert support.text_of(selected, "agent") == named.scope <> "/" <> name
  let assert #(201, nested) =
    send(destination <> "/branch", "branch-again", [
      #("sequence", json.int(1)),
      #("from", json.string("user")),
    ])
  let nested = "/api/v1/sessions/" <> support.text_of(nested, "name")
  list.each([destination, nested], fn(chat) {
    let follow = support.fresh("follow")
    let assert #(202, _) =
      send(chat <> "/messages", "follow", [#("text", json.string(follow))])
    let #(turn, claim) = agent_support.claimed(context, follow)
    assert string.contains(claim, "Careful notes.")
    assert string.contains(
      named.call(context, turn, "recall", "query", fact),
      fact,
    )
    named.finish(context, turn)
  })
}

pub fn a_named_agent_opened_with_a_key_cannot_use_personal_memory_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = named.publish(context)
  let key =
    key_support.key_for(
      context,
      "local",
      team: None,
      agent: Some("person/local/" <> name),
      seconds: 3600,
    )
  let question = support.fresh("question")
  let assert #(202, _) =
    key_support.say(context, key, support.fresh("program"), question)
  let #(turn, claim) = agent_support.claimed(context, question)
  assert string.contains(claim, "Careful notes.")
  assert named.tool_call(context, turn, "recall", "query", "Private notes")
    == #(403, "{\"error\":\"tool_denied\"}")
  assert named.tool_call(context, turn, "remember", "text", "Private notes")
    == #(403, "{\"error\":\"tool_denied\"}")
  named.finish(context, turn)
}
