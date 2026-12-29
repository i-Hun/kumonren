//// What the owner of a card fixes before any commit exists: everything of a
//// pin but the two heads and the pull request. The card completes the pin.

import change_github.{type Problem} as github
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/result

/// What the owner fixes before any commit exists: everything of a pin but the
/// two heads and the pull request.
pub type Standing {
  Standing(
    owner: String,
    repo: String,
    id: Int,
    base: String,
    workflows: List(Int),
  )
}

fn fields_decoder() -> Decoder(Standing) {
  use owner <- decode.field("owner", decode.string)
  use repo <- decode.field("repo", decode.string)
  use id <- decode.field("repository_id", decode.int)
  use base <- decode.field("base", decode.string)
  use workflows <- decode.field("workflows", decode.list(decode.int))
  decode.success(Standing(owner, repo, id, base, workflows))
}

/// The five fields and no other.
pub fn decoder() -> Decoder(Standing) {
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  use standing <- decode.then(fields_decoder())
  case dict.size(fields) == 5 && valid(standing) {
    True -> decode.success(standing)
    False -> decode.failure(standing, "a standing change")
  }
}

pub fn read(text: String) -> Result(Standing, Problem) {
  json.parse(text, decoder()) |> result.replace_error(github.InvalidPin)
}

fn valid(standing: Standing) -> Bool {
  github.settings(
    standing.owner,
    standing.repo,
    standing.id,
    standing.base,
    standing.workflows,
  )
}

fn to_fields(standing: Standing) -> github.Fields {
  [
    #("owner", json.string(standing.owner)),
    #("repo", json.string(standing.repo)),
    #("repository_id", json.int(standing.id)),
    #("base", json.string(standing.base)),
    #("workflows", json.array(standing.workflows, json.int)),
  ]
}

pub fn text(standing: Standing) -> String {
  json.object(to_fields(standing)) |> json.to_string
}

/// The operation that completes a standing change, without a pull request yet.
pub fn completed(standing: Standing, start: String, head: String) -> String {
  list.append(to_fields(standing), [
    #("base_sha", json.string(start)),
    #("head_sha", json.string(head)),
    #("pull", json.int(0)),
  ])
  |> json.object
  |> json.to_string
}

/// Reads the head of one branch before anything is pinned.
pub fn tip(standing: Standing, ref: String) -> String {
  github.line(
    "get_commit",
    [
      #("sha", json.string(ref)),
      #("detail", json.string("none")),
      #("owner", json.string(standing.owner)),
      #("repo", json.string(standing.repo)),
    ],
    [],
  )
}

/// The head that a `tip` call answered with.
pub fn tip_sha(standing: Standing, text: String) -> Result(String, Problem) {
  let decoder = {
    use actual <- decode.field("sha", decode.string)
    use link <- decode.field("html_url", decode.string)
    decode.success(#(actual, link))
  }
  use #(actual, link) <- result.try(github.parse(text, decoder))
  let url = "https://github.com/" <> standing.owner <> "/" <> standing.repo
  case github.sha(actual) && link == url <> "/commit/" <> actual {
    True -> Ok(actual)
    False -> Error(github.Mismatch)
  }
}
