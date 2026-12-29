//// Import of skills from a repository or an uploaded archive. An
//// import only makes drafts: they are checked and reviewed like any other, and
//// the MCP servers it names are connected by the usual steps.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/reply
import hub/skill_archive
import hub/skill_archive/problem
import hub/skill_replies
import hub/skill_source
import hub/skills.{Skill}
import people.{type Person}
import rights
import skill_hub
import wisp.{type Request, type Response}

/// An archive of `skill_archive.limit_packed` bytes in Base64, and the rest.
const body_limit = 14_000_000

type Wanted {
  FromGit(path: String, url: String, commit: String)
  Uploaded(path: String, archive: String)
}

pub fn create(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let request = wisp.set_max_body_size(request, body_limit)
  use scope <- in_scope(request)
  use wanted <- skill_replies.body(request, wanted())
  // Rights first: the hub fetches nothing for whoever may not write here.
  case skills.may(context, person.id, rights.Write, scope) {
    Error(stop) -> skill_replies.answer_about("unknown_scope", Error(stop))
    Ok(Nil) ->
      case read(context, wanted) {
        Error(refusal) -> refused(refusal)
        Ok(#(source, package)) ->
          skill_replies.answer_about("unknown_scope", {
            use imported <- result.map(
              skill_hub.import_package(
                skill_hub.postgres(context.database),
                id: new_id(),
                scope:,
                source:,
                package:,
                person: person.id,
              )
              |> result.map_error(Skill),
            )
            imported_fields(imported)
          })
      }
  }
}

/// What was imported into a scope, for whoever writes there: an administrator
/// finds here the MCP servers to connect.
pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- in_scope(request)
  skill_replies.answer_about("unknown_scope", {
    use Nil <- result.try(skills.may(context, person.id, rights.Write, scope))
    use found <- result.map(
      skill_hub.list_imports(skill_hub.postgres(context.database), scopes: [
        scope,
      ])
      |> result.map_error(Skill),
    )
    [
      #(
        "imports",
        json.array(found, fn(imported) {
          json.object(imported_fields(imported))
        }),
      ),
    ]
  })
}

/// Where a version came from, for the answer about it.
pub fn origin_json(origin: Option(#(skill_hub.Source, String))) -> Json {
  json.nullable(origin, fn(origin) {
    let #(source, sha256) = origin
    json.object([#("sha256", json.string(sha256)), ..source_fields(source)])
  })
}

fn in_scope(request: Request, next: fn(String) -> Response) -> Response {
  case skill_replies.query(request, "scope") {
    Some(scope) -> next(scope)
    None -> reply.problem("missing_scope", 422)
  }
}

fn wanted() -> decode.Decoder(Wanted) {
  let text = fn(name, next) {
    decode.optional_field(name, "", decode.string, next)
  }
  use url <- text("url")
  use commit <- text("commit")
  use archive <- text("archive")
  use path <- text("path")
  case url, archive {
    "", "" -> decode.failure(Uploaded("", ""), "url or archive")
    _, "" -> decode.success(FromGit(path:, url:, commit:))
    "", _ -> decode.success(Uploaded(path:, archive:))
    _, _ -> decode.failure(Uploaded("", ""), "url or archive")
  }
}

type Refused {
  Fetch(skill_source.Problem)
  Archive(problem.Problem)
  NotBase64
  Package(skill_hub.PackageRefusal)
}

fn read(
  context: Context,
  wanted: Wanted,
) -> Result(#(skill_hub.Source, skill_hub.Package), Refused) {
  use #(bytes, entries) <- result.try(files(context, wanted))
  let path = trim_slashes(wanted.path)
  let sha256 =
    crypto.hash(crypto.Sha256, bytes)
    |> bit_array.base16_encode
    |> string.lowercase
  let source = case wanted {
    FromGit(url:, commit:, ..) ->
      skill_hub.git_source(url:, commit:, path:, sha256:)
    Uploaded(..) -> skill_hub.archive_source(path:, sha256:)
  }
  skill_hub.read_package(entries, under: path)
  |> result.map(fn(package) { #(source, package) })
  |> result.map_error(Package)
}

fn files(
  context: Context,
  wanted: Wanted,
) -> Result(#(BitArray, List(skill_hub.Entry)), Refused) {
  use bytes <- result.try(case wanted {
    FromGit(url:, commit:, ..) ->
      skill_source.fetch(context.skill_sources, url:, commit:)
      |> result.map_error(Fetch)
    Uploaded(archive:, ..) ->
      bit_array.base64_decode(archive)
      |> result.replace_error(NotBase64)
  })
  use entries <- result.map(
    skill_archive.read(bytes) |> result.map_error(Archive),
  )
  case wanted {
    // An archive of a commit holds everything in one directory of its own.
    FromGit(..) -> #(
      bytes,
      list.filter_map(entries, fn(entry) {
        skill_hub.below_top(entry) |> option.to_result(Nil)
      }),
    )
    Uploaded(..) -> #(bytes, entries)
  }
}

fn trim_slashes(path: String) -> String {
  string.split(path, "/")
  |> list.filter(fn(part) { part != "" })
  |> string.join("/")
}

fn refused(refusal: Refused) -> Response {
  case refusal {
    Fetch(problem) -> {
      let #(word, status) = case problem {
        skill_source.CommitRequired -> #("commit_required", 422)
        skill_source.InvalidUrl -> #("invalid_url", 422)
        skill_source.HostNotAllowed -> #("host_not_allowed", 422)
        skill_source.PrivateAddress -> #("private_address", 422)
        skill_source.NotFoundAtSource -> #("not_found_at_source", 422)
        skill_source.SourceRefused -> #("source_refused", 502)
        skill_source.SourceUnreachable -> #("source_unreachable", 502)
        skill_source.TooLarge -> #("too_large", 413)
      }
      reply.problem(word, status)
    }
    Archive(problem.TooLarge) -> reply.problem("too_large", 413)
    Archive(problem.TooManyFiles) -> reply.problem("too_many_files", 422)
    Archive(problem.Unsupported) -> reply.problem("unsupported_archive", 422)
    Archive(problem.Corrupt) -> reply.problem("corrupt_archive", 422)
    NotBase64 -> reply.problem("invalid_archive", 422)
    Package(skill_hub.PackageRefusal(code:, path:, left_out:)) ->
      reply.ok(
        [
          #("error", json.string(code)),
          #("path", json.string(path)),
          #("left_out", left_out_json(left_out)),
        ],
        422,
      )
  }
}

fn imported_fields(imported: skill_hub.Imported) -> List(#(String, Json)) {
  [
    #("id", json.string(imported.id)),
    #("scope", json.string(imported.scope)),
    #("source", json.object(source_fields(imported.source))),
    #(
      "skills",
      json.array(imported.skills, fn(skill) {
        json.object([
          #("name", json.string(skill.name)),
          #("version", json.int(skill.version)),
          #("sha256", json.string(skill.sha256)),
        ])
      }),
    ),
    #("left_out", left_out_json(imported.left_out)),
    #(
      "mcp_servers",
      json.array(imported.servers, fn(server) {
        json.object([
          #("name", json.string(server.name)),
          #("url", json.string(server.url)),
          #("transport", json.string(server.transport)),
        ])
      }),
    ),
    #("imported_by", json.string(imported.imported_by)),
    #(
      "imported_at",
      json.string(timestamp.to_rfc3339(
        imported.imported_at,
        calendar.utc_offset,
      )),
    ),
  ]
}

fn source_fields(source: skill_hub.Source) -> List(#(String, Json)) {
  [
    #("kind", json.string(skill_hub.source_kind(source))),
    #("url", json.string(source.url)),
    #("commit", json.string(source.commit)),
    #("path", json.string(source.path)),
    #("package_sha256", json.string(source.sha256)),
  ]
}

fn left_out_json(left_out: List(skill_hub.LeftOut)) -> Json {
  json.array(left_out, fn(left) {
    json.object([
      #("path", json.string(left.path)),
      #("reason", json.string(left.reason)),
    ])
  })
}

fn new_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}
