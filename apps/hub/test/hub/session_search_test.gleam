import gleam/http.{Get, Post}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp
import hub/api_session_support as browser
import hub/company_people as company
import hub/context.{type Context}
import hub/conversation_list_support as conversations
import hub/openapi
import hub/support
import people.{type Person}
import rights
import session_erasure
import session_imports
import sessions
import wisp/simulate

fn exchange(
  context: Context,
  person: Person,
  team: Option(String),
  name: String,
  question: String,
  answer: String,
) -> #(String, String) {
  let fresh = support.fresh("id")
  let assert Ok(id) = case team, person == people.local_user {
    Some(team), _ ->
      context.conversations.open_team(person.id, team, name, fresh)
    None, False -> context.conversations.open(person.id, name, fresh)
    None, True -> Ok(name)
  }
  let assert Ok(_) =
    session_imports.exchange(
      context.database,
      session_id: id,
      id: support.fresh("exchange"),
      text: question,
      answer:,
      sandbox_name: "local",
      at: timestamp.system_time(),
    )
  let assert Ok([sessions.Entry(turn: Some(turn), ..)]) =
    sessions.read_session(context.turns, session_id: id)
  #(id, turn.turn_id)
}

fn search(context: Context, person: Person, query: String) -> String {
  let request =
    support.post("/api/v1/session-search", support.access_token, "search", [
      #("query", json.string(query)),
    ])
  let assert #(200, body) = case person == people.local_user {
    True -> support.send(context, request)
    False ->
      conversations.call(context, person, Post, "session-search", [], request)
  }
  body
}

pub fn the_local_user_finds_only_their_own_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let ann = company.someone(database, "Ann")
  let query = support.fresh("Query%_")
  let name = support.fresh("local")
  let #(_, turn) = exchange(context, people.local_user, None, name, query, "OK")
  let raced = {
    use <- conversations.after_owners(context)
    let _ = exchange(context, ann, None, support.fresh("private"), query, "OK")
    Nil
  }
  let body =
    search(raced, people.local_user, "  " <> string.lowercase(query) <> " ")
  let assert Some([hit]) =
    openapi.items(openapi.at(openapi.parse(body), ["matches"]))
  assert openapi.at(hit, ["link"])
    == openapi.Text("/app/c/" <> name <> "#turn-" <> turn)
  assert openapi.at(hit, ["source"]) == openapi.Text("question")
  assert openapi.at(hit, ["snippet"]) == openapi.Text(query)
  let assert Ok(_) = session_erasure.erase(database, [name])
  assert search(context, people.local_user, query) == "{\"matches\":[]}"
}

pub fn a_team_member_finds_only_their_turn_and_only_while_a_member_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(context, signed_in, id) = browser.company(context, "Ann")
  let assert Ok(ann) = people.find_person(context.people, person_id: id)
  let bob = company.someone(database, "Bob")
  use admin <- company.with_administrator(database)
  let team = company.team_of(database, admin, ann.id)
  company.lead(database, admin, team, bob.id)
  let name = support.fresh("same")
  let #(_, turn) =
    exchange(
      context,
      ann,
      Some(team),
      name,
      "When?",
      "{\"text\":\"Due \\\"Friday\\\"\"}",
    )
  let _ = exchange(context, bob, Some(team), name, "When?", "Due today")
  let request =
    browser.ask(signed_in, Post, "/api/v1/session-search")
    |> browser.with_key(signed_in.form_key)
    |> simulate.json_body(json.object([#("query", json.string("due"))]))
  let assert #(200, body) = support.send(context, request)
  let assert Some([hit]) =
    openapi.items(openapi.at(openapi.parse(body), ["matches"]))
  assert openapi.at(hit, ["source"]) == openapi.Text("reply")
  assert openapi.at(hit, ["snippet"]) == openapi.Text("Due \"Friday\"")
  assert search(context, ann, "text") == "{\"matches\":[]}"
  assert openapi.at(hit, ["turn_id"]) == openapi.Text(turn)
  assert openapi.at(hit, ["link"])
    == openapi.Text("/app/t/" <> team <> "/" <> name <> "#turn-" <> turn)
  let assert #(200, conversation) =
    support.send(
      context,
      browser.ask(
        signed_in,
        Get,
        "/api/v1/teams/" <> team <> "/sessions/" <> name,
      ),
    )
  assert string.contains(conversation, turn)
  assert search(context, bob, "Friday") == "{\"matches\":[]}"
  let assert Ok(administrator) =
    people.find_person(context.people, person_id: admin)
  assert search(context, administrator, "Friday") == "{\"matches\":[]}"
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member: ann.id,
      role: None,
      seen: 1,
      person: admin,
    )
  assert support.send(context, request) == #(200, "{\"matches\":[]}")
}

pub fn no_other_inputs_and_no_unbounded_or_empty_query_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let call = fn(fields) {
    support.send(
      context,
      support.post(
        "/api/v1/session-search",
        support.access_token,
        "search",
        fields,
      ),
    )
  }
  let field = fn(text) { #("query", json.string(text)) }
  let assert #(200, _) = call([field(string.repeat("a", 200))])
  use invalid <- list.each([
    [],
    [field(" ")],
    [field("a\u{0000}")],
    [field(string.repeat("a", 201))],
    [field("private"), #("person", json.string("bob"))],
  ])
  assert call(invalid) == #(422, "{\"error\":\"invalid_query\"}")
}
