//// Which files are taken and under what name.

import files
import files/domain
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import objects
import pog

fn new_file(
  turn_id: Option(String),
  name: String,
  content: BitArray,
) -> Result(domain.File, domain.Invalid) {
  domain.new_file(session_id: "s", person_id: "p", turn_id:, name:, content:)
  |> result.map(fn(new) { new.file })
}

fn kept_name(name: String) -> Result(String, domain.Invalid) {
  new_file(None, name, <<"a":utf8>>) |> result.map(fn(file) { file.name })
}

pub fn a_name_is_the_last_part_of_a_path_on_one_line_test() -> Nil {
  use #(given, expected) <- list.each([
    #("report.csv", "report.csv"),
    #("отчёт за май.xlsx", "отчёт за май.xlsx"),
    #("/sandbox/out/report.csv", "report.csv"),
    #("..\\..\\report.csv", "report.csv"),
    #("../../.ssh/authorized_keys", "authorized_keys"),
    #("a\r\nb\u{0000}\u{0085}.csv", "ab.csv"),
    // Shown as "annexe.pdf" by a reader who follows the mark.
    #("ann\u{202E}fdp.exe", "annfdp.exe"),
    #("a\u{200B}\u{FEFF}\u{2066}.csv", "a.csv"),
    #("  a b  ", "a b"),
    #("-rf", "-rf"),
  ])
  assert kept_name(given) == Ok(expected)
}

pub fn a_name_that_names_no_file_is_refused_test() -> Nil {
  use name <- list.each(["", " ", ".", "..", "out/", "a/..", "\u{202E}", "\n"])
  assert kept_name(name) == Error(domain.InvalidName)
}

pub fn invalid_files_are_refused_even_when_postgres_is_unavailable_test() -> Nil {
  let database = pog.named_connection(process.new_name("no_files_pool"))
  let bucket = objects.in_memory()
  assert files.attach(
      database,
      bucket,
      session_id: "s",
      person_id: "p",
      name: "..",
      content: <<1>>,
    )
    == Error(files.InvalidName)
}

pub fn a_long_name_keeps_its_end_test() -> Nil {
  let assert Ok(latin) = kept_name(string.repeat("a", 5000) <> ".xlsx")
  assert latin == string.repeat("a", 195) <> ".xlsx"
  let assert Ok(cyrillic) = kept_name(string.repeat("я", 5000) <> ".xlsx")
  assert string.ends_with(cyrillic, "я.xlsx")
  assert string.code_unit_size(cyrillic) <= 200
}

pub fn the_size_has_two_ends_test() -> Nil {
  let largest = <<0:size({ domain.byte_limit * 8 })>>
  let assert Ok(file) = new_file(None, "a", largest)
  assert file.bytes == domain.byte_limit
  assert new_file(None, "a", <<largest:bits, 0>>) == Error(domain.TooLarge)
  assert new_file(None, "a", <<>>) == Error(domain.Empty)
}

pub fn the_last_bytes_fit_exactly_test() -> Nil {
  let used = domain.person_limit - 3
  assert domain.has_room(used, 3)
  assert !domain.has_room(used, 4)
}

/// The id tells files apart by turn, name and content, and by nothing else.
pub fn the_same_file_has_the_same_id_test() -> Nil {
  let id = fn(turn_id, name, content) {
    let assert Ok(file) = new_file(turn_id, name, content)
    file.id
  }
  let ids = [
    id(None, "a", <<"1":utf8>>),
    id(None, "a", <<"2":utf8>>),
    id(None, "b", <<"1":utf8>>),
    id(Some("t"), "a", <<"1":utf8>>),
    id(Some("u"), "a", <<"1":utf8>>),
  ]
  assert list.unique(ids) == ids
  assert id(Some("t"), "x/a", <<"1":utf8>>) == id(Some("t"), "a", <<"1":utf8>>)
}
