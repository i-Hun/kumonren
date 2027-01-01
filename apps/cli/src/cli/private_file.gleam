//// A file that only the person may read, from the moment it exists.

import gleam/bit_array
import gleam/crypto
import gleam/result
import simplifile

/// Writes the text and puts it in the place of `path` at once. A failure leaves
/// the old file whole. The directory of `path` has to be there.
pub fn replace(
  path: String,
  text: String,
) -> Result(Nil, simplifile.FileError) {
  staged(path, fn(new) {
    use Nil <- result.try(simplifile.write(new, text))
    simplifile.set_permissions_octal(new, 0o600)
  })
}

/// `fill` makes the new file. It gets a path in a directory that nobody else may
/// enter, so that nobody can open the file before its own permissions are set.
pub fn staged(
  path: String,
  fill: fn(String) -> Result(Nil, simplifile.FileError),
) -> Result(Nil, simplifile.FileError) {
  let private = path <> "." <> random()
  use Nil <- result.try(simplifile.create_directory(private))
  let written = {
    use Nil <- result.try(simplifile.set_permissions_octal(private, 0o700))
    // Not the name of the directory: whoever saw that could not guess this one.
    let new = private <> "/" <> random()
    use Nil <- result.try(fill(new))
    simplifile.rename(new, path)
  }
  let _ = simplifile.delete(private)
  written
}

fn random() -> String {
  bit_array.base16_encode(crypto.strong_random_bytes(8))
}
