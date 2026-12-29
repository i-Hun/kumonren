import gleam/string
import gleeunit
import references.{Diff, File, Folder, NotPublic, Page}

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn references_are_found_in_the_order_of_the_text_test() -> Nil {
  assert references.find(
      "see @file:a.gleam\nand\t@folder:src @diff @diff:lib @url:https://example.org/x a@file:b @other",
    )
    == [
      File("a.gleam"),
      Folder("src"),
      Diff("."),
      Diff("lib"),
      Page("https://example.org/x"),
    ]
}

pub fn only_a_public_https_page_is_read_test() -> Nil {
  let assert Ok(instruction) = references.page("https://example.org/orders")
  assert string.contains(instruction, "web/web_url_read")
  assert references.expanded_by_cli("text\n" <> instruction)
  assert references.page("http://example.org") == Error(NotPublic)
  assert references.page("https://127.0.0.1/private") == Error(NotPublic)
  assert references.page("https://user:pass@example.org") == Error(NotPublic)
  assert references.page("https://example.org:8443/x") == Error(NotPublic)
  assert references.page("https://example.org/" <> string.repeat("a", 2048))
    == Error(NotPublic)
}
