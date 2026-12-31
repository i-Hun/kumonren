import cli/private_file
import gleam/int
import gleam/list
import gleam/string
import simplifile

pub fn nobody_else_can_reach_a_file_while_it_is_written_test() -> Nil {
  let root = root()
  let path = root <> "/secret"
  let assert Ok(Nil) =
    private_file.staged(path, fn(new) {
      assert mode(parent(new)) == 0o700
      simplifile.write(new, "text")
    })
  assert simplifile.read(path) == Ok("text")
  assert simplifile.read_directory(root) == Ok(["secret"])
  let assert Ok(Nil) = simplifile.delete(root)
  Nil
}

pub fn a_written_file_is_for_its_owner_and_a_failure_leaves_nothing_test() -> Nil {
  let root = root()
  let path = root <> "/secret"
  assert private_file.replace(path, "one") == Ok(Nil)
  assert private_file.replace(path, "two") == Ok(Nil)
  assert simplifile.read(path) == Ok("two")
  assert mode(path) == 0o600
  assert private_file.staged(path, fn(_) { Error(simplifile.Enospc) })
    == Error(simplifile.Enospc)
  assert simplifile.read(path) == Ok("two")
  assert simplifile.read_directory(root) == Ok(["secret"])
  let assert Ok(Nil) = simplifile.delete(root)
  Nil
}

fn root() -> String {
  let root =
    "/tmp/kumonren-private-" <> int.to_string(int.random(1_000_000_000))
  let assert Ok(Nil) = simplifile.create_directory_all(root)
  root
}

fn parent(path: String) -> String {
  let parts = string.split(path, "/")
  parts |> list.take(list.length(parts) - 1) |> string.join("/")
}

fn mode(path: String) -> Int {
  let assert Ok(info) = simplifile.file_info(path)
  int.bitwise_and(info.mode, 0o777)
}
