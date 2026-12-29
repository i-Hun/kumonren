//// What `kumonren chatgpt` keeps in its directory: the record of the sign-in,
//// and in `serve`, which alone the model gateway sees, the access token.

import cli/chatgpt_grant.{type Kept, Kept} as grant
import gleam/list
import gleam/result
import gleam/string
import simplifile

/// The file that could not be read or written.
pub type NotKept {
  NotKept(path: String)
}

pub fn served_file(directory: String) -> String {
  directory <> "/serve/access-token"
}

pub fn record_file(directory: String) -> String {
  directory <> "/credential.json"
}

/// Without a record, a new one with its own id of this host.
pub fn load(directory: String) -> Result(Kept, NotKept) {
  let path = record_file(directory)
  case simplifile.read(path) {
    Ok(text) -> grant.decode(text) |> result.replace_error(NotKept(path))
    Error(simplifile.Enoent) ->
      Ok(Kept(grant.new_host_id(), "", "", "", "", ""))
    Error(_) -> Error(NotKept(path))
  }
}

pub fn save(directory: String, kept: Kept) -> Result(Nil, NotKept) {
  write(record_file(directory), grant.encode(kept))
}

pub fn serve(directory: String, access_token: String) -> Result(Nil, NotKept) {
  write(served_file(directory), access_token)
}

/// Deletes the tokens and keeps the registration for the next sign-in.
pub fn forget(directory: String, kept: Kept) -> Result(Nil, NotKept) {
  let served = served_file(directory)
  use Nil <- result.try(case simplifile.delete(served) {
    Ok(Nil) | Error(simplifile.Enoent) -> Ok(Nil)
    Error(_) -> Error(NotKept(served))
  })
  save(directory, Kept(..kept, id_token: "", refresh_token: ""))
}

/// Replaces the file at once, readable by the owner from its first byte on. A
/// directory that was there before keeps the permissions of the person.
fn write(path: String, text: String) -> Result(Nil, NotKept) {
  let parts = string.split(path, "/")
  let parent = list.take(parts, list.length(parts) - 1) |> string.join("/")
  let new = path <> ".new"
  {
    use Nil <- result.try(create(parent))
    use Nil <- result.try(simplifile.write(new, ""))
    use Nil <- result.try(simplifile.set_permissions_octal(new, 0o600))
    use Nil <- result.try(simplifile.write(new, text))
    simplifile.rename(new, path)
  }
  |> result.replace_error(NotKept(path))
}

fn create(directory: String) -> Result(Nil, simplifile.FileError) {
  case simplifile.is_directory(directory) {
    Ok(True) -> Ok(Nil)
    Ok(False) | Error(_) -> {
      use Nil <- result.try(simplifile.create_directory_all(directory))
      simplifile.set_permissions_octal(directory, 0o700)
    }
  }
}
