//// The calls of the operations on sharing and on proposed changes: success
//// and each error.

import gleam/http.{Get, Post, Put}
import gleam/http/request as http_request
import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support
import hub/openapi.{type Operation}
import hub/openapi_calls
import hub/openapi_skill_calls
import hub/skill_support.{type Skills}
import hub/support
import skill_hub
import wisp/simulate

pub fn sharing_operation(of: Operation) -> Nil {
  use skills <- skill_support.with_skills
  case of.method, of.path {
    Get, "/api/v1/skills/{name}/access" -> access(of, skills)
    Put, "/api/v1/skills/{name}/access" -> change_access(of, skills)
    Get, "/api/v1/skill-proposals" -> proposals(of, skills)
    Get, "/api/v1/skill-proposals/{id}" -> proposal(of, skills)
    Put, "/api/v1/skill-proposals/{id}" -> propose(of, skills)
    Post, "/api/v1/skill-proposals/{id}/decision" -> decide(of, skills)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn access(of: Operation, skills: Skills) -> Nil {
  let _ =
    skill_support.draft(skills, skill_support.mine, "1", "Read the table.")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.access_request(
        skills,
        skill_support.mine,
        skills.team,
        skill_hub.given,
        0,
      ),
    )
  let path = "/" <> skills.name <> "/access"
  let request = skill_support.call(Get, path, skill_support.mine)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let shown = ask(200, request)
  assert string.contains(shown.1, "\"with\":\"" <> skills.team <> "\"")
  assert string.contains(shown.1, "\"given\":true")
  openapi_calls.covered(of, [
    shown,
    ask(401, openapi_calls.without_token(request)),
    ask(403, skill_support.call(Get, path, "company")),
    ask(404, skill_support.call(Get, path, skills.foreign)),
    ask(422, http_request.set_query(request, [])),
    ..openapi_skill_calls.failures(of, skills, request)
  ])
}

fn change_access(of: Operation, skills: Skills) -> Nil {
  let _ =
    skill_support.draft(skills, skill_support.mine, "1", "Read the table.")
  let request =
    skill_support.access_request(
      skills,
      skill_support.mine,
      skills.team,
      skill_hub.given,
      0,
    )
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let path = "/" <> skills.name <> "/access"
  let given = ask(200, request)
  assert given.1 == "{\"replayed\":false}"
  assert ask(200, request).1 == "{\"replayed\":true}"
  // Somebody who has not seen that change looks again.
  let late =
    ask(
      409,
      skill_support.access_request(
        skills,
        skill_support.mine,
        skills.team,
        skill_hub.not_given,
        0,
      ),
    )
  // A member of a team does not share what the team owns.
  let _ = skill_support.draft(skills, skills.team, "1", "Of the team.")
  let denied =
    ask(
      403,
      skill_support.access_request(
        skills,
        skills.team,
        skill_support.mine,
        skill_hub.given,
        0,
      ),
    )
  openapi_calls.covered(of, [
    given,
    late,
    denied,
    ask(
      400,
      openapi_calls.raw(skill_support.call(Put, path, skill_support.mine), "{"),
    ),
    ask(401, openapi_calls.without_token(request)),
    ask(
      404,
      skill_support.access_request(
        skills,
        skills.foreign,
        skill_support.mine,
        skill_hub.given,
        0,
      ),
    ),
    ask(
      413,
      skill_support.access_request(
        skills,
        skill_support.mine,
        string.repeat("a", 200_000),
        skill_hub.given,
        0,
      ),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ask(
      422,
      skill_support.access_request(
        skills,
        skill_support.mine,
        skill_support.mine,
        skill_hub.given,
        0,
      ),
    ),
    ..openapi_skill_calls.failures(of, skills, request)
  ])
}

/// A skill of the local user in use, and the id of a change that their team
/// proposes to it.
fn proposed(skills: Skills) -> String {
  skill_support.published(skills, skill_support.mine, "1", "Read the table.")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.use_request(skills, skill_support.mine, 1, 0),
    )
  proposed_again(skills)
}

fn proposed_again(skills: Skills) -> String {
  let id = support.fresh("p")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.propose_request(
        skills,
        id,
        skill_support.mine,
        skills.team,
        "Read both tables.",
      ),
    )
  id
}

/// Two changes between scopes that the person does not write in: one to a
/// skill of another team, one to a skill of the company, which they only use.
fn between_others(skills: Skills) -> List(String) {
  let _ =
    skill_support.published_by_others(
      skills.context.database,
      "company",
      skills.name,
    )
  [
    skill_support.proposed_by_others(skills, skills.foreign, "team/others"),
    skill_support.proposed_by_others(skills, "company", skills.foreign),
  ]
}

fn proposals(of: Operation, skills: Skills) -> Nil {
  let id = proposed(skills)
  let others = between_others(skills)
  let request = skill_support.proposal_call(Get, "")
  let shown = openapi_calls.expect(skills.context, of, 200, request)
  assert string.contains(shown.1, id)
  assert string.contains(shown.1, "\"state\":\"waiting\"")
  assert !list.any(others, string.contains(shown.1, _))
  openapi_calls.covered(of, [
    shown,
    openapi_calls.expect(
      skills.context,
      of,
      401,
      openapi_calls.without_token(request),
    ),
    ..openapi_skill_calls.failures(of, skills, request)
  ])
}

fn proposal(of: Operation, skills: Skills) -> Nil {
  let id = proposed(skills)
  let request = skill_support.proposal_call(Get, "/" <> id)
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let shown = ask(200, request)
  assert string.contains(shown.1, "Read both tables.")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.decision_request(id, skill_support.take(2)),
    )
  let taken = ask(200, request)
  assert string.contains(taken.1, "\"state\":\"taken\"")
  assert string.contains(taken.1, "\"version\":2")
  assert string.contains(taken.1, "\"decided_by\":\"local\"")
  let other = proposed_again(skills)
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.decision_request(other, skill_support.decline("No tables.")),
    )
  let declined = ask(200, skill_support.proposal_call(Get, "/" <> other))
  assert string.contains(declined.1, "\"state\":\"declined\"")
  assert string.contains(declined.1, "\"answer\":\"No tables.\"")
  openapi_calls.covered(of, [
    shown,
    ask(401, openapi_calls.without_token(request)),
    ask(404, skill_support.proposal_call(Get, "/" <> support.fresh("p"))),
    // What the person neither writes nor sent looks like nothing.
    ..list.append(
      list.map(between_others(skills), fn(id) {
        ask(404, skill_support.proposal_call(Get, "/" <> id))
      }),
      [
        ask(422, skill_support.proposal_call(Get, "/a~b")),
        ..openapi_skill_calls.failures(of, skills, request)
      ],
    )
  ])
}

fn propose(of: Operation, skills: Skills) -> Nil {
  skill_support.published(skills, skill_support.mine, "1", "Read the table.")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.use_request(skills, skill_support.mine, 1, 0),
    )
  let id = support.fresh("p")
  let of_team = fn(id, text) {
    skill_support.propose_request(
      skills,
      id,
      skill_support.mine,
      skills.team,
      text,
    )
  }
  let request = of_team(id, "Read both tables.")
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let stored = ask(200, request)
  assert stored.1 == "{\"replayed\":false}"
  assert ask(200, request).1 == "{\"replayed\":true}"
  let unfit =
    skill_support.proposal_call(Put, "/" <> support.fresh("p"))
    |> skill_support.with_json([
      #("scope", json.string(skill_support.mine)),
      #("name", json.string(skills.name)),
      #("from", json.string(skills.team)),
      #("base", json.int(1)),
      #("note", json.string("No front matter.")),
      ..skill_support.files("Words alone.")
    ])
  let refused = ask(422, unfit)
  assert string.contains(refused.1, "check_failed")
  // More than a request may carry elsewhere.
  let long = ask(200, of_team(support.fresh("p"), string.repeat("a", 300_000)))
  // Nobody proposes from a scope in which they do not write.
  let not_from =
    ask(
      422,
      skill_support.propose_request(
        skills,
        id,
        skill_support.mine,
        "company",
        "Ours.",
      ),
    )
  assert string.contains(not_from.1, "\"field\":\"from\"")
  // A skill that nobody shared with the person looks like none.
  let hidden =
    skill_support.propose_request(
      skills,
      support.fresh("p"),
      skills.foreign,
      skill_support.mine,
      "Mine.",
    )
  openapi_calls.covered(of, [
    stored,
    long,
    not_from,
    refused,
    ask(
      400,
      openapi_calls.raw(skill_support.proposal_call(Put, "/" <> id), "{"),
    ),
    ask(401, openapi_calls.without_token(request)),
    ask(403, api_session_support.without_form_key(skills.context, request)),
    ask(404, hidden),
    ask(409, of_team(id, "Read no table.")),
    ask(413, of_team(id, string.repeat("a", 3_500_000))),
    ask(415, simulate.string_body(request, "Hello")),
    ..openapi_skill_calls.failures(of, skills, request)
  ])
}

fn decide(of: Operation, skills: Skills) -> Nil {
  let id = proposed(skills)
  let request = skill_support.decision_request(id, skill_support.take(2))
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  let blank =
    ask(422, skill_support.decision_request(id, skill_support.decline(" ")))
  let taken = ask(200, request)
  assert taken.1 == "{\"replayed\":false}"
  assert ask(200, request).1 == "{\"replayed\":true}"
  // The files of the proposal are the draft now.
  let assert #(200, stored) =
    skill_support.send(
      skills,
      skill_support.call(
        Get,
        "/" <> skills.name <> "/versions/2",
        skill_support.mine,
      ),
    )
  assert string.contains(stored, "Read both tables.")
  // A member of the team that owns the skill sees a proposal and does not
  // decide on it.
  let _ =
    skill_support.published_by_others(
      skills.context.database,
      skills.team,
      skills.name,
    )
  let to_team = support.fresh("p")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.propose_request(
        skills,
        to_team,
        skills.team,
        skill_support.mine,
        "Ours.",
      ),
    )
  let denied =
    ask(
      403,
      skill_support.decision_request(to_team, skill_support.decline("No.")),
    )
  // Whoever only sent it does not learn more about the owner.
  skill_support.shared_with_me(skills, skills.foreign)
  let sent = support.fresh("p")
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.propose_request(
        skills,
        sent,
        skills.foreign,
        skill_support.mine,
        "Mine.",
      ),
    )
  openapi_calls.covered(of, [
    blank,
    taken,
    denied,
    ask(
      400,
      openapi_calls.raw(
        skill_support.proposal_call(Post, "/" <> id <> "/decision"),
        "{",
      ),
    ),
    ask(401, openapi_calls.without_token(request)),
    ask(404, skill_support.decision_request(sent, skill_support.decline("No."))),
    ask(409, skill_support.decision_request(id, skill_support.decline("No."))),
    ask(
      413,
      skill_support.decision_request(
        id,
        skill_support.decline(string.repeat("a", 200_000)),
      ),
    ),
    ask(415, simulate.string_body(request, "Hello")),
    ..openapi_skill_calls.failures(of, skills, request)
  ])
}
