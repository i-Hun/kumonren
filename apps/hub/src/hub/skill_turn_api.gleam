//// The skills that an agent reads during a turn, for the person of the
//// session. It never writes one. The agent of a team reads only what the team
//// and everyone may use: nothing of the person's own.
////
//// A person publishes in their own scope without a second pair of eyes, so
//// such a skill reaches no agent but their own one, shared or not. An agent
//// that people wrote is no skill.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/reply
import hub/skill_replies
import hub/skills.{type Stop, Skill}
import hub/turn_access
import registry
import rights
import skill_hub
import wisp.{type Request, type Response}

/// The most skills that one list names: more would not fit a tool result.
const list_limit = 100

/// How much of a description a list shows.
const description_limit = 200

type Wanted {
  Find(words: String)
  Read(scope: String, name: String)
}

pub fn call(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- turn_access.require_turn(request, context, turn_id)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running(request, context, turn_id)
  case decode.run(body, decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) ->
      case
        access.team(context, grant.session_id),
        access.owner_of(context, grant.session_id)
      {
        Ok(team), Ok(owner) ->
          act(context, owner, team, wanted)
          |> result.map(content)
          |> skill_replies.answer
        _, _ -> reply.problem("try_again", 503)
      }
  }
}

fn decoder() -> Decoder(Wanted) {
  use action <- decode.field("action", decode.string)
  case action {
    "list" -> {
      use words <- decode.optional_field("words", "", decode.string)
      decode.success(Find(words))
    }
    "read" -> {
      use scope <- decode.field("scope", decode.string)
      use name <- decode.field("name", decode.string)
      decode.success(Read(scope, name))
    }
    _ -> decode.failure(Find(""), "action")
  }
}

fn act(
  context: Context,
  owner: String,
  team: Option(String),
  wanted: Wanted,
) -> Result(String, Stop) {
  use usable <- result.try(skills.scopes(context, owner, rights.Use))
  let scopes = case team {
    None -> usable
    Some(team) ->
      list.filter(usable, fn(scope) { scope == team || scope == "company" })
  }
  let store = skill_hub.postgres(context.db)
  case wanted {
    Find(words) ->
      skill_hub.find_skills(store, scopes:, label: skills.in_use, words:)
      |> result.map(fn(found) {
        list.filter(found, fn(skill) {
          !skill.agent && vouched(skill.scope, owner, team)
        })
        |> listed
      })
    Read(scope, name) -> {
      use <- bool.guard(
        when: !vouched(scope, owner, team),
        return: Error(skill_hub.Refused(registry.NotFound)),
      )
      use skill <- result.try(skill_hub.read_skill(
        store,
        scopes:,
        scope:,
        name:,
        label: skills.in_use,
      ))
      case skill.agent {
        True -> Error(skill_hub.Refused(registry.NotFound))
        False -> Ok(shown(skill))
      }
    }
  }
  |> result.map_error(Skill)
}

fn vouched(scope: String, owner: String, team: Option(String)) -> Bool {
  !string.starts_with(scope, "personal/")
  || { team == None && scope == "personal/" <> owner }
}

fn listed(found: List(skill_hub.Found)) -> String {
  case list.split(found, list_limit) {
    #([], _) -> "no skill found"
    #(first, rest) -> {
      let lines = list.map(first, line) |> string.join("\n")
      case rest {
        [] -> lines
        _ -> lines <> "\nmore skills: narrow the list with words"
      }
    }
  }
}

/// One skill in one line of bounded size, whatever its description holds.
fn line(skill: skill_hub.Found) -> String {
  let description =
    skill.description
    |> string.replace("\r\n", " ")
    |> string.replace("\r", " ")
    |> string.replace("\n", " ")
    |> string.to_utf_codepoints
    |> list.take(description_limit)
    |> string.from_utf_codepoints
  skill.scope <> " " <> skill.name <> ": " <> description
}

fn shown(skill: skill_hub.Skill) -> String {
  let files =
    list.map(skill.files, fn(file) {
      "\n\n--- " <> file.path <> " ---\n" <> file.text
    })
    |> string.concat
  skill.name <> ", version " <> int.to_string(skill.version) <> files
}

fn content(text: String) -> List(#(String, Json)) {
  [#("content", json.string(text))]
}
