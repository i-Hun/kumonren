//// Read-only team projects alongside authored pages. Resolve the current
//// audience first. Assembly gets only published fields and anonymous labels;
//// neither an old version nor a search document is kept.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/order
import gleam/result
import gleam/string
import pog
import storage
import wiki
import wiki/sharing/sql
import wiki_page.{type Head, type Page, type Sections, Head, Page} as page

pub type Eligible =
  fn(String, String) -> Result(Bool, storage.Failure)

pub fn projected(id: String) -> Bool {
  string.starts_with(id, "project-")
}

pub fn read(
  db: pog.Connection,
  id: String,
  scopes: List(String),
  sections: Sections,
  eligible: Eligible,
) -> Result(Page, wiki.Refusal) {
  case projected(id) {
    False -> wiki.read(db, id, scopes:, sections:)
    True -> {
      use found <- result.try(projects(db, scopes, id, eligible))
      list.first(found) |> result.replace_error(wiki.NotFound)
    }
  }
}

pub fn pages(
  db: pog.Connection,
  scopes: List(String),
  sections: Sections,
  query: String,
  limit: Int,
  eligible: Eligible,
) -> Result(List(Head), wiki.Refusal) {
  use authored <- result.try(wiki.pages(db, scopes:, sections:, query:, limit:))
  use live <- result.map(projects(db, scopes, "", eligible))
  case live {
    [] -> authored
    _ -> {
      let words =
        string.lowercase(query)
        |> string.replace("\n", " ")
        |> string.split(" ")
        |> list.filter(fn(word) { word != "" })
        |> list.take(20)
      let matching =
        list.filter_map(live, fn(project) {
          case matches(project, words) {
            True -> Ok(project.head)
            False -> Error(Nil)
          }
        })
      list.append(authored, matching)
      |> list.sort(fn(a, b) {
        case
          string.compare(string.lowercase(a.title), string.lowercase(b.title))
        {
          order.Eq -> string.compare(a.id, b.id)
          other -> other
        }
      })
      |> list.take(limit)
    }
  }
}

fn matches(project: Page, words: List(String)) -> Bool {
  case words, project.history {
    [], _ -> True
    _, [] -> False
    _, [current, ..] -> {
      let texts = list.map(current.statements, fn(fact) { fact.text })
      let text = string.join([current.title, ..texts], " ") |> string.lowercase
      list.all(words, string.contains(text, _))
    }
  }
}

fn projects(
  db: pog.Connection,
  scopes: List(String),
  id: String,
  eligible: Eligible,
) -> Result(List(Page), wiki.Refusal) {
  let teams = list.filter(scopes, string.starts_with(_, "team/"))
  use <- bool.guard(teams == [], Ok([]))
  use owners <- result.try(run(sql.contributors(db, teams, id)))
  use pairs <- result.try(
    list.try_fold(owners.rows, [], fn(pairs, row) {
      let person = string.drop_start(row.owner_scope, 9)
      use allowed <- result.map(eligible(person, row.team))
      case allowed {
        True -> [row.team <> "/" <> row.owner_scope, ..pairs]
        False -> pairs
      }
    })
    |> result.map_error(wiki.Failed),
  )
  use <- bool.guard(pairs == [], Ok([]))
  use found <- result.map(run(sql.published(db, pairs, id)))
  found.rows
  |> list.group(fn(row) { row.project_id })
  |> dict.values
  |> list.filter_map(fn(rows) {
    use first <- result.map(list.first(rows))
    assemble(first, rows)
  })
}

fn assemble(first: sql.PublishedRow, rows: List(sql.PublishedRow)) -> Page {
  let head =
    Head(
      first.project_id,
      first.team,
      page.Project,
      "",
      first.project,
      1,
      first.confirmed_at,
    )
  let conflicts =
    list.group(rows, fn(row) { row.field })
    |> dict.map_values(fn(_, group) {
      case group {
        [] -> False
        [one, ..rest] -> list.any(rest, fn(row) { row.value != one.value })
      }
    })
  let statements =
    list.map(rows, fn(row) {
      let prefix = case dict.get(conflicts, row.field) {
        Ok(True) -> "Conflict: "
        Ok(False) | Error(Nil) -> ""
      }
      page.Statement(
        prefix <> row.field <> ": " <> row.value,
        "Contributor " <> row.contributor,
        False,
      )
    })
  let snapshot = page.Version(1, "", head.title, head.confirmed_at, statements)
  Page(head, [snapshot])
}

fn run(query: Result(a, pog.QueryError)) -> Result(a, wiki.Refusal) {
  result.map_error(query, fn(error) { wiki.Failed(storage.failure(error)) })
}
