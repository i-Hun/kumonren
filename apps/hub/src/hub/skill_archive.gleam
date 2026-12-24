//// The files of a ZIP or gzip-compressed tar archive, read into memory with
//// limits on their number and size. Nothing is written to disk, no link is
//// followed and no name is trusted: `skill_hub.read_package` judges the paths.

import gleam/bit_array
import gleam/bool
import hub/skill_archive/tar
import hub/skill_archive/zip
import skill_hub

pub const limit_packed = 10_000_000

pub const limit_unpacked = 30_000_000

pub const limit_entries = 2000

/// "too_large", "too_many_files", "unsupported_archive" or "corrupt_archive".
pub type Problem =
  String

pub fn read(bytes: BitArray) -> Result(List(skill_hub.Entry), Problem) {
  use <- bool.guard(
    when: bit_array.byte_size(bytes) > limit_packed,
    return: Error("too_large"),
  )
  case bytes {
    <<0x1f, 0x8b, _:bytes>> ->
      tar.read(bytes, limit: limit_unpacked, entries: limit_entries)
    <<"PK":utf8, _:bytes>> ->
      zip.read(bytes, limit: limit_unpacked, entries: limit_entries)
    _ -> Error("unsupported_archive")
  }
}
