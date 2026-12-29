//// Read-only dependency update example. No runner or Hub client.

import cli/exit
import cli/project
import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/io
import gleam/json
import gleam/list
import gleam/result
import gleam/string

pub type Access {
  Deny
  Allow(repository: String, owner: String, base_sha: String)
}

pub type Pins {
  Pins(profile_sha256: String, recipe_sha256: String)
}

// Trusted inputs to the example, independent of both documents.
pub const example_access =
  Allow(
    repository: "github.com/example/hello-gleam",
    owner: "example",
    base_sha: "58bb3ac48f2aa23a77d52c968d1203abc78cb54b",
  )

pub const example_pins =
  Pins(
    profile_sha256: "d4a08be29fc0d8a666812bb181e260a81b251d30ea764ccca808b047cb9b2c29",
    recipe_sha256: "de01e320d62548477d416ae324828cee19d6d8037b539956e3d8eda43f701faf",
  )

pub type Failure {
  AccessDenied
  ProfilePinMismatch
  RecipePinMismatch
  InvalidProfile
  InvalidRecipe
  VersionMismatch
}

const max_bytes = 4096

/// The caller supplies the authorization decision and the two reviewed hashes.
/// Neither a matching digest nor a valid document confers access.
pub fn preview(
  access: Access,
  pins: Pins,
  profile_bytes: BitArray,
  recipe_bytes: BitArray,
) -> Result(String, Failure) {
  use <- bool.guard(access == Deny, Error(AccessDenied))
  use <- bool.guard(
    bit_array.byte_size(profile_bytes) > max_bytes,
    Error(InvalidProfile),
  )
  use <- bool.guard(
    bit_array.byte_size(recipe_bytes) > max_bytes,
    Error(InvalidRecipe),
  )
  use <- bool.guard(
    sha256(profile_bytes) != pins.profile_sha256,
    Error(ProfilePinMismatch),
  )
  use <- bool.guard(
    sha256(recipe_bytes) != pins.recipe_sha256,
    Error(RecipePinMismatch),
  )
  use profile <- result.try(document(
    profile_bytes,
    11,
    profile_decoder(),
    InvalidProfile,
  ))
  use <- bool.guard(!authorized(access, profile), Error(AccessDenied))
  use recipe <- result.try(document(
    recipe_bytes,
    10,
    recipe_decoder(),
    InvalidRecipe,
  ))
  use <- bool.guard(
    profile.version != "gleam-project/v1"
      || recipe.version != "dependency-update/v1"
      || recipe.profile_version != profile.version,
    Error(VersionMismatch),
  )
  use <- bool.guard(!valid_profile(profile), Error(InvalidProfile))
  use <- bool.guard(!valid_recipe(recipe), Error(InvalidRecipe))
  Ok(plan(profile, recipe, pins))
}

fn sha256(bytes: BitArray) -> String {
  crypto.hash(crypto.Sha256, bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn authorized(access: Access, profile: Profile) -> Bool {
  case access {
    Deny -> False
    Allow(repository, owner, base_sha) ->
      repository == profile.repository
      && owner == profile.owner
      && base_sha == profile.base_sha
  }
}

// Both v1 objects are flat, every field is mandatory and no value may
// contain a colon. Count separators before JSON decoding can hide duplicate
// keys. Extra fields, including repeated ones, are not extensions.
fn document(
  bytes: BitArray,
  fields: Int,
  decoder: Decoder(a),
  invalid: Failure,
) -> Result(a, Failure) {
  use text <- result.try(
    bit_array.to_string(bytes) |> result.replace_error(invalid),
  )
  use <- bool.guard(
    list.length(string.split(text, ":")) != fields + 1,
    Error(invalid),
  )
  json.parse(text, decoder) |> result.replace_error(invalid)
}

type Profile {
  Profile(
    version: String,
    repository: String,
    owner: String,
    base_sha: String,
    tools: List(String),
    update: List(String),
    format: List(String),
    build: List(String),
    tests: List(String),
    seconds: Int,
    files: Int,
  )
}

fn profile_decoder() -> Decoder(Profile) {
  let strings = decode.list(decode.string)
  use version <- decode.field("version", decode.string)
  use repo <- decode.field("repository", decode.string)
  use owner <- decode.field("owner", decode.string)
  use base <- decode.field("base_sha", decode.string)
  use tools <- decode.field("tools", strings)
  use update <- decode.field("update_argv", strings)
  use format <- decode.field("format_argv", strings)
  use build <- decode.field("build_argv", strings)
  use tests <- decode.field("test_argv", strings)
  use seconds <- decode.field("max_seconds", decode.int)
  use files <- decode.field("max_changed_files", decode.int)
  decode.success(Profile(
    version,
    repo,
    owner,
    base,
    tools,
    update,
    format,
    build,
    tests,
    seconds,
    files,
  ))
}

fn valid_profile(profile: Profile) -> Bool {
  let repository_ok = case string.split(profile.repository, "/") {
    ["github.com", owner, name] ->
      owner == profile.owner && slug(owner) && slug(name)
    _ -> False
  }
  repository_ok
  && string.code_unit_size(profile.base_sha) == 40
  && result.is_ok(bit_array.base16_decode(profile.base_sha))
  && profile.tools == ["gleam@1.19.2", "erlang@29.2"]
  && profile.update == ["gleam", "deps", "update", "gleam_stdlib"]
  && profile.format == ["gleam", "format", "--check", "src", "test"]
  && profile.build == ["gleam", "build", "--warnings-as-errors"]
  && profile.tests == ["gleam", "test"]
  && profile.seconds > 0
  && profile.seconds <= 300
  && profile.files == 2
}

fn slug(name: String) -> Bool {
  name != ""
  && !string.starts_with(name, "-")
  && !string.ends_with(name, "-")
  && list.all(string.to_graphemes(name), string.contains(
    "abcdefghijklmnopqrstuvwxyz0123456789-",
    _,
  ))
}

type Recipe {
  Recipe(
    version: String,
    profile_version: String,
    dependency: String,
    from: String,
    to: String,
    files: List(String),
    checks: List(String),
    reviewer: String,
    output: String,
    evidence: List(String),
  )
}

fn recipe_decoder() -> Decoder(Recipe) {
  let strings = decode.list(decode.string)
  use version <- decode.field("version", decode.string)
  use profile <- decode.field("profile_version", decode.string)
  use dependency <- decode.field("dependency", decode.string)
  use from <- decode.field("from", decode.string)
  use to <- decode.field("to", decode.string)
  use files <- decode.field("files", strings)
  use checks <- decode.field("required_checks", strings)
  use reviewer <- decode.field("reviewer", decode.string)
  use output <- decode.field("output", decode.string)
  use evidence <- decode.field("evidence", strings)
  decode.success(Recipe(
    version,
    profile,
    dependency,
    from,
    to,
    files,
    checks,
    reviewer,
    output,
    evidence,
  ))
}

fn valid_recipe(recipe: Recipe) -> Bool {
  recipe.dependency == "gleam_stdlib"
  && patch_update(recipe.from, recipe.to)
  && recipe.files == ["gleam.toml", "manifest.toml"]
  && recipe.checks == ["format", "build", "test"]
  && recipe.reviewer == "independent-agent"
  && recipe.output == "pull-request"
  && recipe.evidence == ["dependency-diff", "check-results", "review-report"]
}

fn patch_update(from: String, to: String) -> Bool {
  case release(from), release(to) {
    Ok([major, minor, old]), Ok([next_major, next_minor, new]) ->
      major == next_major && minor == next_minor && old < new
    _, _ -> False
  }
}

fn release(version: String) -> Result(List(Int), Failure) {
  use text <- list.try_map(string.split(version, "."))
  use n <- result.try(int.parse(text) |> result.replace_error(InvalidRecipe))
  case n >= 0 && int.to_string(n) == text {
    True -> Ok(n)
    False -> Error(InvalidRecipe)
  }
}

fn argv(command: List(String)) -> String {
  json.array(command, json.string) |> json.to_string
}

fn plan(profile: Profile, recipe: Recipe, pins: Pins) -> String {
  string.join(
    [
      "Preview only — no commands run or changes made",
      "Repository: "
        <> profile.repository
        <> " (owner: "
        <> profile.owner
        <> ")",
      "Base: " <> profile.base_sha,
      "Profile: " <> profile.version <> " sha256:" <> pins.profile_sha256,
      "Recipe: " <> recipe.version <> " sha256:" <> pins.recipe_sha256,
      "Pin " <> recipe.dependency <> " " <> recipe.from <> " -> " <> recipe.to,
      "Files: " <> string.join(recipe.files, ", "),
      "Tools: " <> string.join(profile.tools, ", "),
      "Limits: "
        <> int.to_string(profile.seconds)
        <> " seconds, "
        <> int.to_string(profile.files)
        <> " files",
      "update: " <> argv(profile.update),
      "Required checks:",
      "  format: " <> argv(profile.format),
      "  build: " <> argv(profile.build),
      "  test: " <> argv(profile.tests),
      "Reviewer: "
        <> recipe.reviewer
        <> " (evidence only; human acceptance required)",
      "Output: " <> recipe.output,
      "Evidence: " <> string.join(recipe.evidence, ", "),
    ],
    "\n",
  )
}

type ExampleFailure {
  Local(project.Failure)
  Refused(Failure)
}

const root = "../.."

fn example_file(name: String, device: Int) -> Result(BitArray, ExampleFailure) {
  let path = "test/dependency_update/" <> name
  use info <- result.try(
    project.file(root, path, device) |> result.map_error(Local),
  )
  project.bytes(root <> "/" <> path, info, max_bytes) |> result.map_error(Local)
}

fn example() -> Result(String, ExampleFailure) {
  use dir <- result.try(project.directory(root) |> result.map_error(Local))
  use profile <- result.try(example_file("profile.json", dir.dev))
  use recipe <- result.try(example_file("recipe.json", dir.dev))
  preview(example_access, example_pins, profile, recipe)
  |> result.map_error(Refused)
}

pub fn main() -> Nil {
  case example() {
    Ok(text) -> io.println(text)
    Error(reason) -> {
      let message = case reason {
        Local(error) -> project.describe(error)
        Refused(error) -> string.inspect(error)
      }
      io.println_error("Preview refused: " <> message)
      ffi.halt(exit.number(exit.Refused))
    }
  }
}
