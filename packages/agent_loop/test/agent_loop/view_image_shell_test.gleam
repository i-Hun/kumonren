//// `view_image` on a real shell. Needs bash and coreutils, as the image of the
//// sandbox has them.

import agent_loop/ports.{ToolCall}
import agent_loop/real_shell
import agent_loop/sandbox_tools/files
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/view_image
import agent_loop/tools.{type ToolReport, Errored, Showed}
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/string

fn sh(directory: String, command: String) -> String {
  let assert sandbox.Output(text:, exit_code: 0, ..) =
    real_shell.shell(directory, command, 60)
  text
}

fn digest(content: BitArray) -> String {
  crypto.hash(crypto.Sha256, content)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// The name of the image is its real digest here, so the report proves which
/// bytes arrived. `between` runs before every command after the first.
fn view(directory: String, path: String, between: String) -> ToolReport {
  let started = process.new_subject()
  view_image.run(
    sandbox.Sandbox(run: fn(command, seconds) {
      case process.receive(started, within: 0), between {
        Error(Nil), _ | _, "" -> Nil
        Ok(Nil), _ -> {
          let _ = sh(directory, between)
          Nil
        }
      }
      process.send(started, Nil)
      Ok(real_shell.shell(directory, command, seconds))
    }),
    fn(content) { Ok(#("image/png", digest(content))) },
    fn(refusal) { refusal },
    ToolCall(
      "c",
      "view_image",
      json.to_string(json.object([#("path", json.string(path))])),
    ),
  )
}

fn size_of(content: String) -> String {
  let assert Ok(#(_, rest)) = string.split_once(content, "image/png, ")
  let assert Ok(#(size, _)) = string.split_once(rest, " bytes")
  size
}

pub fn every_size_arrives_byte_for_byte_test() -> Nil {
  use directory <- real_shell.in_directory
  let part = files.read_bytes
  use size <- list.each([
    1,
    part - 1,
    part,
    part + 1,
    3 * part + 5,
    view_image.byte_limit,
  ])
  let size = int.to_string(size)
  let _ = sh(directory, "head -c " <> size <> " /dev/urandom > a")
  let assert Showed("c", content, image) = view(directory, "a", "")
  assert size_of(content) == size
  assert string.starts_with(sh(directory, "sha256sum a"), image)
}

pub fn hostile_names_are_only_names_test() -> Nil {
  use directory <- real_shell.in_directory
  let _ = sh(directory, "mkdir -p -- папка ./-dir")
  list.each(real_shell.hostile, fn(path) {
    // Another program makes the file, so the name does not pass our quoting.
    let encoded = bit_array.base64_encode(<<path:utf8>>, True)
    let _ =
      sh(
        directory,
        "python3 -I -c \"import base64,sys; open('./'+base64.b64decode(sys.argv[1]).decode(),'wb').write(b'a\\0b')\" "
          <> encoded,
      )
    let assert Showed("c", content, image) = view(directory, path, "")
    assert image == digest(<<"a":utf8, 0, "b":utf8>>)
    assert string.starts_with(content, path <> ": image/png, 3 bytes")
  })
  assert string.trim(sh(directory, "ls | grep -cx pwned || true")) == "0"
}

pub fn what_cannot_be_shown_is_told_test() -> Nil {
  use directory <- real_shell.in_directory
  let _ =
    sh(
      directory,
      "mkdir d; mkfifo p; : > empty; head -c 2000001 /dev/zero > large",
    )
  use #(path, expected) <- list.each([
    #("missing", "missing or not a regular file"),
    #("d", "missing or not a regular file"),
    #("p", "missing or not a regular file"),
    #("empty", "is empty"),
    #("large", "has 2000001 bytes, the limit is 2000000"),
  ])
  let assert Errored("c", message) = view(directory, path, "")
  assert string.contains(message, expected)
}

pub fn a_file_that_changes_meanwhile_is_not_shown_test() -> Nil {
  use directory <- real_shell.in_directory
  use change <- list.each([
    // Other bytes of the same size, fewer bytes and more in front.
    "head -c 200000 /dev/urandom > a", "head -c 10 /dev/zero > a",
    "{ echo x; cat a; } > b; mv b a",
  ])
  let _ = sh(directory, "head -c 200000 /dev/zero > a")
  let assert Errored("c", message) = view(directory, "a", change)
  assert string.contains(message, "changed while it was read")
}

/// What is appended after the digest was taken is not part of the image.
pub fn a_file_that_grows_is_shown_as_it_was_test() -> Nil {
  use directory <- real_shell.in_directory
  let _ = sh(directory, "printf 12345 > a")
  let assert Showed("c", content, image) = view(directory, "a", "printf 6 >> a")
  assert size_of(content) == "5"
  assert image == digest(<<"12345":utf8>>)
}
