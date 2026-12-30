//// The allowlist for a native v1 distribution. All repository paths are fixed
//// by the format, not interpreted as paths on the hub.

import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/regexp
import gleam/result
import gleam/string
import hub/agent_distribution/identity
import hub/agent_distribution/servers
import hub/agent_distribution/skills
import hub/gateway
import hub/skill_archive
import instructions
import skill_hub

const manifest_path = "kumonren-agent.json"

const instructions_path = "instructions.md"

const manifest_limit = 32_768

const text_limit = 16_000

const skill_limit = 65_536

pub type Refusal {
  UnreadableArchive(skill_archive.Problem)
  Paths
  Schema
  Instructions
  Skill(name: String)
}

pub type Distribution {
  Distribution(
    name: String,
    reviewed: String,
    archive: String,
    entries: List(Entry),
  )
}

pub type Entry {
  Entry(name: String, digest: String, content: Content)
}

pub type Content {
  Text(String)
  Package(path: String, package: skill_hub.Package)
  Cron(prompt: String, expression: String, zone: String)
  Mcp(servers.Server)
}

type Schedule {
  Schedule(name: String, prompt: String, cron: String, timezone: String)
}

type Manifest {
  Manifest(
    name: String,
    instructions: Bool,
    skills: List(String),
    schedules: List(Schedule),
    mcp: List(servers.Server),
  )
}

pub fn kind(entry: Entry) -> String {
  case entry.content {
    Text(_) -> "instructions"
    Package(..) -> "skill"
    Cron(..) -> "schedule"
    Mcp(_) -> "mcp"
  }
}

pub fn read(bytes: BitArray) -> Result(Distribution, Refusal) {
  use unpacked <- result.try(
    skill_archive.read_plain(bytes) |> result.map_error(UnreadableArchive),
  )
  use files <- result.try(relative_files(unpacked))
  use raw <- result.try(file(files, manifest_path))
  use text <- result.try(
    bounded_text(raw, manifest_limit) |> result.replace_error(Schema),
  )
  use wanted <- result.try(
    json.parse(text, manifest_decoder()) |> result.replace_error(Schema),
  )
  use Nil <- result.try(validate(wanted, text))
  let paths = [manifest_path, ..list.map(wanted.skills, skill_path)]
  let paths = case wanted.instructions {
    True -> [instructions_path, ..paths]
    False -> paths
  }
  use <- bool.guard(dict.size(files) != list.length(paths), Error(Paths))
  use digests <- result.try(
    list.try_map(list.sort(paths, string.compare), fn(path) {
      file(files, path)
      |> result.map(fn(bytes) { [path, identity.digest(bytes)] })
    }),
  )
  use guidance <- result.try(read_instructions(files, wanted.instructions))
  use packages <- result.try(list.try_map(wanted.skills, read_skill(files, _)))
  let schedules =
    list.map(wanted.schedules, fn(schedule) {
      let Schedule(name, prompt, cron, zone) = schedule
      Entry(name, identity.hash([prompt, cron, zone]), Cron(prompt, cron, zone))
    })
  let mcp =
    list.map(wanted.mcp, fn(server) {
      let tools =
        list.flat_map(server.tools, fn(tool) { [tool.name, tool.description] })
      Entry(
        server.name,
        identity.hash([server.description, server.url, ..tools]),
        Mcp(server),
      )
    })
  let archive = case wanted.skills {
    [] -> ""
    _ -> identity.digest(bytes)
  }
  Ok(Distribution(
    wanted.name,
    identity.hash(list.flatten(digests)),
    archive,
    list.flatten([option.values([guidance]), packages, schedules, mcp]),
  ))
}

fn relative_files(
  files: List(skill_archive.File),
) -> Result(Dict(String, BitArray), Refusal) {
  use #(_, found) <- result.map(
    list.try_fold(files, #(None, dict.new()), fn(state, file) {
      use #(root, path) <- result.try(
        string.split_once(file.path, "/") |> result.replace_error(Paths),
      )
      use <- bool.guard(
        root == ""
          || root == "."
          || root == ".."
          || string.contains(root, "\\")
          || string.code_unit_size(root) > 256
          || gateway.hides(root)
          || { option.is_some(state.0) && state.0 != Some(root) }
          || dict.has_key(state.1, path),
        Error(Paths),
      )
      Ok(#(Some(root), dict.insert(state.1, path, file.body)))
    }),
  )
  found
}

fn file(
  files: Dict(String, BitArray),
  path: String,
) -> Result(BitArray, Refusal) {
  dict.get(files, path) |> result.replace_error(Paths)
}

type TextProblem {
  NotBoundedText
}

fn bounded_text(bytes: BitArray, limit: Int) -> Result(String, TextProblem) {
  use <- bool.guard(bit_array.byte_size(bytes) > limit, Error(NotBoundedText))
  bit_array.to_string(bytes) |> result.replace_error(NotBoundedText)
}

fn read_instructions(
  files: Dict(String, BitArray),
  included: Bool,
) -> Result(Option(Entry), Refusal) {
  use <- bool.guard(!included, Ok(None))
  use bytes <- result.try(file(files, instructions_path))
  use text <- result.try(
    bounded_text(bytes, text_limit) |> result.replace_error(Instructions),
  )
  let text = string.trim(text)
  use <- bool.guard(
    text == ""
      || list.length(string.to_utf_codepoints(text))
      > instructions.max_characters
      || gateway.hides(text)
      || string.starts_with(text, "#!"),
    Error(Instructions),
  )
  Ok(Some(Entry("personal", identity.digest(<<text:utf8>>), Text(text))))
}

fn skill_path(name: String) -> String {
  "skills/" <> name <> "/SKILL.md"
}

fn read_skill(
  files: Dict(String, BitArray),
  name: String,
) -> Result(Entry, Refusal) {
  let path = skill_path(name)
  use bytes <- result.try(file(files, path))
  use <- bool.guard(
    bit_array.byte_size(bytes) > skill_limit,
    Error(Skill(name)),
  )
  use package <- result.map(
    skills.prepare(name, [skill_hub.file_entry(path, bytes)])
    |> result.replace_error(Skill(name)),
  )
  Entry(name, identity.digest(bytes), Package("skills/" <> name, package))
}

fn exact(fields: List(String), decoder: Decoder(value)) -> Decoder(value) {
  use found <- decode.then(decode.dict(decode.string, decode.dynamic))
  case
    dict.size(found) == list.length(fields)
    && list.all(fields, dict.has_key(found, _))
  {
    True -> decoder
    False -> {
      use value <- decode.then(decoder)
      decode.failure(value, "the documented fields")
    }
  }
}

fn manifest_decoder() -> Decoder(Manifest) {
  exact(["version", "name", "instructions", "skills", "schedules", "mcp"], {
    use version <- decode.field("version", decode.int)
    use name <- decode.field("name", decode.string)
    use instructions <- decode.field("instructions", decode.bool)
    use skills <- decode.field("skills", decode.list(decode.string))
    use schedules <- decode.field("schedules", decode.list(schedule_decoder()))
    use mcp <- decode.field("mcp", decode.list(server_decoder()))
    let manifest = Manifest(name, instructions, skills, schedules, mcp)
    case version {
      1 -> decode.success(manifest)
      _ -> decode.failure(manifest, "version 1")
    }
  })
}

fn schedule_decoder() -> Decoder(Schedule) {
  exact(["name", "prompt", "cron", "timezone"], {
    use name <- decode.field("name", decode.string)
    use prompt <- decode.field("prompt", decode.string)
    use cron <- decode.field("cron", decode.string)
    use timezone <- decode.field("timezone", decode.string)
    decode.success(Schedule(name, prompt, cron, timezone))
  })
}

fn server_decoder() -> Decoder(servers.Server) {
  exact(["name", "description", "url", "tools"], {
    use name <- decode.field("name", decode.string)
    use description <- decode.field("description", decode.string)
    use url <- decode.field("url", decode.string)
    use tools <- decode.field("tools", decode.list(tool_decoder()))
    decode.success(servers.Server(name, description, url, tools))
  })
}

fn tool_decoder() -> Decoder(servers.Tool) {
  exact(["name", "description"], {
    use name <- decode.field("name", decode.string)
    use description <- decode.field("description", decode.string)
    decode.success(servers.Tool(name, description))
  })
}

fn validate(manifest: Manifest, text: String) -> Result(Nil, Refusal) {
  let Manifest(name, instructions, skills, schedules, mcp) = manifest
  use <- bool.guard(
    !instructions && skills == [] && schedules == [] && mcp == [],
    Error(Schema),
  )
  use <- bool.guard(
    !slug(name)
      || !names(skills, 12)
      || !names(list.map(schedules, fn(s) { s.name }), 8)
      || !names(list.map(mcp, fn(s) { s.name }), 8),
    Error(Schema),
  )
  use <- bool.guard(
    !list.all(schedules, fn(s) {
      visible(s.prompt, 8000) && visible(s.cron, 120) && visible(s.timezone, 96)
    }),
    Error(Schema),
  )
  use <- bool.guard(
    !list.all(mcp, fn(s) {
      visible(s.description, 512)
      && visible(s.url, 512)
      && s.tools != []
      && list.length(s.tools) <= 8
      && list.length(list.unique(list.map(s.tools, fn(t) { t.name })))
      == list.length(s.tools)
      && list.all(s.tools, fn(t) {
        visible(t.name, 48) && visible(t.description, 512)
      })
    }),
    Error(Schema),
  )
  // OTP's JSON decoder merges duplicates. After exact object decoding, every
  // key is accounted for; count lexical keys too, ignoring quoted strings.
  use tokens <- result.try(
    regexp.from_string("\"[^\"\\\\]*(?:\\\\.[^\"\\\\]*)*\"[ \\t\\r\\n]*:?")
    |> result.replace_error(Schema),
  )
  let keys =
    regexp.scan(tokens, text)
    |> list.count(fn(m) { string.ends_with(m.content, ":") })
  let wanted =
    6
    + 4
    * list.length(schedules)
    + list.fold(mcp, 0, fn(total, s) { total + 4 + 2 * list.length(s.tools) })
  case keys == wanted {
    True -> Ok(Nil)
    False -> Error(Schema)
  }
}

fn visible(text: String, limit: Int) -> Bool {
  string.code_unit_size(text) <= limit
  && string.trim(text) != ""
  && !gateway.hides(text)
}

fn names(names: List(String), limit: Int) -> Bool {
  list.length(names) <= limit
  && names == list.unique(names)
  && list.all(names, slug)
}

fn slug(name: String) -> Bool {
  string.code_unit_size(name) <= 48
  && case <<name:utf8>> {
    <<letter, rest:bytes>> if letter >= 97 && letter <= 122 -> slug_tail(rest)
    _ -> False
  }
}

fn slug_tail(bytes: BitArray) -> Bool {
  case bytes {
    <<>> -> True
    <<letter, rest:bytes>>
      if { letter >= 97 && letter <= 122 }
      || { letter >= 48 && letter <= 57 }
      || letter == 45
    -> slug_tail(rest)
    _ -> False
  }
}
