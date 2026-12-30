//// Archives are read with limits, and no link in them is followed.

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/string
import hub/skill_archive
import hub/skill_archive/problem
import hub/skill_packages
import skill_hub

fn package(entries: List(skill_hub.Entry)) -> skill_hub.Package {
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  package
}

fn files() -> List(skill_packages.Item) {
  [
    skill_packages.item("s/SKILL.md", skill_packages.instructions("s")),
    skill_packages.item("s/more.md", string.repeat("more ", 20_000)),
    skill_packages.Item("s/link.md", bit_array.from_string("/etc/passwd"), True),
  ]
}

pub fn zip_and_tar_give_the_same_package_test() -> Nil {
  let assert Ok(zip) = skill_archive.read(skill_packages.zip(files()))
  let assert Ok(tar) = skill_archive.read(skill_packages.tar_gz(files()))
  assert zip == tar
  let found = package(zip)
  assert list.map(found.left_out, fn(left) { #(left.path, left.reason) })
    == [#("s/link.md", "link")]
}

pub fn distribution_only_reads_git_tar_archives_test() -> Nil {
  let input =
    skill_packages.zip([skill_packages.item("dist/instructions.md", "Notes")])
  assert skill_archive.read_plain(input) == Error(problem.Unsupported)
}

pub fn distribution_reads_regular_files_in_archive_order_test() -> Nil {
  let archive =
    skill_packages.tar_gz([
      skill_packages.item("dist/", ""),
      skill_packages.item("dist/instructions.md", "Notes"),
      skill_packages.item("dist/kumonren-agent.json", "{}"),
    ])
  assert skill_archive.read_plain(archive)
    == Ok([
      skill_archive.File("dist/instructions.md", <<"Notes":utf8>>),
      skill_archive.File("dist/kumonren-agent.json", <<"{}":utf8>>),
    ])
}

pub fn distribution_requires_the_complete_tar_terminator_test() -> Nil {
  let tar =
    skill_packages.tar([skill_packages.item("dist/instructions.md", "Notes")])
  let assert Ok(truncated) =
    bit_array.slice(tar, 0, bit_array.byte_size(tar) - 512)
  assert skill_archive.read_plain(skill_packages.gzip(truncated))
    == Error(problem.Corrupt)
}

pub fn distribution_rejects_a_truncated_gzip_stream_test() -> Nil {
  let gzip =
    skill_packages.tar_gz([skill_packages.item("dist/instructions.md", "Notes")])
  let assert Ok(truncated) =
    bit_array.slice(gzip, 0, bit_array.byte_size(gzip) - 1)
  assert skill_archive.read_plain(truncated) == Error(problem.Corrupt)
}

pub fn distribution_counts_directory_records_toward_the_limit_test() -> Nil {
  let directories =
    list.repeat(Nil, skill_archive.limit_entries)
    |> list.index_map(fn(_, index) {
      skill_packages.item("dir-" <> int.to_string(index) <> "/", "")
    })
  let archive =
    skill_packages.tar_gz([
      skill_packages.item("instructions.md", "Notes"),
      ..directories
    ])
  assert skill_archive.read_plain(archive) == Error(problem.TooManyFiles)
}

pub fn what_is_no_archive_is_refused_test() -> Nil {
  assert skill_archive.read(<<"plain text":utf8>>) == Error(problem.Unsupported)
  assert skill_archive.read(<<0x1f, 0x8b, 1, 2, 3>>) == Error(problem.Corrupt)
  assert skill_archive.read(<<"PK":utf8, 3, 4, 0:size(400)>>)
    == Error(problem.Corrupt)
  let tar = skill_packages.tar_gz(files())
  let assert Ok(cut) = bit_array.slice(tar, 0, 900)
  assert skill_archive.read(cut) == Error(problem.Corrupt)
}

pub fn a_large_archive_is_refused_test() -> Nil {
  let large = <<0x1f, 0x8b, 0:size({ 10_000_000 * 8 })>>
  assert skill_archive.read(large) == Error(problem.TooLarge)
}

pub fn entries_that_share_their_bytes_are_refused_test() -> Nil {
  let content = <<0:size({ 4_500_000 * 8 })>>
  let bytes = skill_packages.overlapping(content, 7)
  assert skill_archive.read(bytes) == Error(problem.Corrupt)
}

pub fn too_many_entries_are_refused_test() -> Nil {
  let items =
    list.repeat(Nil, 2001)
    |> list.index_map(fn(_, index) {
      skill_packages.item(int.to_string(index), "")
    })
  assert skill_archive.read(skill_packages.zip(items))
    == Error(problem.TooManyFiles)
  assert skill_archive.read(skill_packages.tar_gz(items))
    == Error(problem.TooManyFiles)
}
