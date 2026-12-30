//// One search for the conversation list and for an interactive turn. The
//// caller supplies the authenticated person or the right of the live claim,
//// never an owner, team or session id from the search arguments.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/access
import hub/context.{type Context, type Owned}
import hub/person_answers
import hub/reply
import hub/written_agent
import people.{type Person}
import rights
import session_erasure
import session_matches
import skill_hub
import storage
import wisp.{type Request, type Response}

pub type Failure {
  InvalidQuery
  Unavailable
}

type Reach {
  MyList
  Only(Option(String))
}

pub fn search(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  case find(context, person.id, MyList, decode.run(body, query())) {
    Ok(matches) -> wisp.json_response(matches, 200)
    Error(InvalidQuery) -> reply.problem("invalid_query", 422)
    Error(Unavailable) -> reply.problem("try_again", 503)
  }
}

pub fn for_agent(
  context: Context,
  right: rights.SessionRight,
  arguments: String,
) -> Result(String, Failure) {
  find(context, right.person, Only(right.team), json.parse(arguments, query()))
}

fn query() -> decode.Decoder(String) {
  use fields <- decode.then(decode.dict(decode.string, decode.string))
  case dict.to_list(fields) {
    [#("query", text)] -> decode.success(text)
    _ -> decode.failure("", "only query")
  }
}

fn find(
  context: Context,
  person: String,
  reach: Reach,
  given: Result(String, error),
) -> Result(String, Failure) {
  use text <- result.try(result.replace_error(given, InvalidQuery))
  use query <- result.try(
    session_matches.query(text) |> option.to_result(InvalidQuery),
  )
  use owned <- result.try(owned(context, person) |> result.map_error(failed))
  use scopes <- result.try(
    context.conversations.scopes(person)
    |> person_answers.logged_rights
    |> result.replace_error(Unavailable),
  )
  let allowed =
    list.fold(owned, dict.new(), fn(named, row) {
      let #(id, name, team) = row
      let current = case team {
        None -> True
        Some(scope) -> list.contains(scopes, scope)
      }
      let within = case reach {
        MyList -> True
        Only(here) -> here == team
      }
      case current && within {
        True -> dict.insert(named, id, #(name, team))
        False -> named
      }
    })
  use matches <- result.try(matches(context, reach, dict.keys(allowed), query))
  use hits <- result.try(
    list.try_map(matches, fn(hit) {
      use #(name, team) <- result.map(
        dict.get(allowed, hit.session_id) |> result.replace_error(Unavailable),
      )
      shown(name, team, hit)
    }),
  )
  Ok(
    json.object([#("matches", json.preprocessed_array(hits))]) |> json.to_string,
  )
}

fn matches(
  context: Context,
  reach: Reach,
  ids: List(String),
  query: session_matches.Query,
) -> Result(List(session_matches.Match), Failure) {
  case reach {
    MyList | Only(Some(_)) ->
      session_matches.find(context.database, ids, query)
      |> result.map_error(failed)
    Only(None) -> default_matches(context, ids, query)
  }
}

fn default_matches(
  context: Context,
  ids: List(String),
  query: session_matches.Query,
) -> Result(List(session_matches.Match), Failure) {
  // A new conversation and its selection can appear together. Filter by
  // selection before applying the search limit, in the same snapshot.
  let snapshot = {
    use tx <- storage.snapshot(context.database)
    use chosen <- result.try(
      skill_hub.chosen_agents(tx, ids)
      |> result.map_error(fn(refusal) {
        let _ = written_agent.refused(refusal)
        Unavailable
      }),
    )
    let searchable =
      list.filter(ids, fn(id) {
        case dict.get(chosen, id) {
          Ok(agent) -> !written_agent.personal_scope(agent.scope)
          Error(Nil) -> True
        }
      })
    session_matches.find(tx, searchable, query) |> result.map_error(failed)
  }
  snapshot |> result.map_error(failed) |> result.flatten
}

/// The local user owns every session without a rights row. Read the existing
/// ids first: a colleague's new ownership is recorded before their first
/// message, so a concurrent creation cannot slip into the allow-list.
fn owned(
  context: Context,
  person: String,
) -> Result(List(Owned), storage.Failure) {
  use <- bool.lazy_guard(!access.is_local(person), fn() {
    context.conversations.of_person(person)
  })
  use ids <- result.try(session_erasure.all(context.database))
  use owners <- result.map(context.conversations.of_all())
  let by_id =
    list.fold(owners, dict.new(), fn(index, row) {
      dict.insert(index, row.1.0, row)
    })
  list.filter_map(ids, fn(id) {
    case dict.get(by_id, id) {
      Ok(#(owner, _)) if owner != person -> Error(Nil)
      Ok(#(_, #(_, name, Some(team)))) -> Ok(#(id, name, Some(team)))
      Ok(#(_, #(_, _, None))) | Error(Nil) -> Ok(#(id, id, None))
    }
  })
}

fn shown(
  name: String,
  scope: Option(String),
  hit: session_matches.Match,
) -> json.Json {
  let team = option.map(scope, string.replace(_, "team/", ""))
  let root = case team {
    Some(team) -> "/app/t/" <> uri.percent_encode(team) <> "/"
    None -> "/app/c/"
  }
  let link =
    root
    <> uri.percent_encode(name)
    <> "#turn-"
    <> uri.percent_encode(hit.turn_id)
  let source = case hit.question {
    True -> "question"
    False -> "reply"
  }
  json.object([
    #("name", json.string(name)),
    #("team", json.nullable(team, json.string)),
    #("turn_id", json.string(hit.turn_id)),
    #("source", json.string(source)),
    #("snippet", json.string(hit.snippet)),
    #("link", json.string(link)),
  ])
}

fn failed(failure: storage.Failure) -> Failure {
  case failure {
    storage.Unavailable -> Nil
    storage.Defect(detail) | storage.Constraint(detail) ->
      wisp.log_error("session search: " <> detail)
  }
  Unavailable
}
