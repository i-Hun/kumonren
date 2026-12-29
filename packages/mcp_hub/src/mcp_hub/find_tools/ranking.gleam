//// How well a tool answers a question. Pure.

import gleam/int
import gleam/list
import gleam/result
import gleam/string
import mcp_hub/catalog.{type Entry, type Server, type Tool}

/// A score for each word, 0 for not at all. A word in the name of the tool
/// counts most, and the word itself twice as much as one like it.
pub fn scores(
  words: List(String),
  server: Entry,
  about: Server,
  tool: Tool,
) -> List(Int) {
  let texts = [
    #(6, split(tool.name)),
    #(2, split(tool.description)),
    #(1, split(server.name <> " " <> about.description)),
  ]
  use asked <- list.map(words)
  use best, #(value, text) <- list.fold(texts, 0)
  let score = case list.contains(text, asked) {
    True -> 2 * value
    False ->
      case list.any(text, is_like(_, asked)) {
        True -> value
        False -> 0
      }
  }
  int.max(best, score)
}

/// The first words of a question, each only as a whole: a part of `GitHub` would
/// find `GitLab`. So `findCustomer` does not find `find_customer`.
pub fn words(text: String) -> List(String) {
  string.slice(text, 0, question_limit)
  |> codes
  |> plain_words
  |> list.unique
  |> list.take(words_limit)
}

const question_limit = 1000

const words_limit = 16

/// Languages change the end of a word, the more letters the longer it is.
fn is_like(word: String, asked: String) -> Bool {
  let begins = fn(cut) { string.starts_with(word, string.drop_end(asked, cut)) }
  singular(word) == singular(asked)
  || case string.length(asked) {
    length if length > 5 -> begins(2)
    5 -> begins(1)
    4 -> begins(0)
    _ -> False
  }
}

/// Of an English word. It may be no word, but one word always gives the same.
fn singular(word: String) -> String {
  let ends = string.ends_with(word, _)
  let long = string.length(word) > 4
  case long && ends("ies"), long && list.any(["xes", "ches", "shes"], ends) {
    True, _ -> string.drop_end(word, 3) <> "y"
    _, True -> string.drop_end(word, 2)
    _, _ ->
      case ends("s") && !ends("ss") && word != "s" {
        True -> string.drop_end(word, 1)
        False -> word
      }
  }
}

/// Words between marks, and also the parts of a name like `findCustomer`. The
/// name stays a word too, so `github` finds `GitHub`.
fn split(text: String) -> List(String) {
  let codes = codes(text)
  [codes, parts(codes, Other, 0, []) |> list.reverse]
  |> list.map(plain_words)
  |> list.transpose
  |> list.flatten
  |> list.unique
}

fn codes(text: String) -> List(Int) {
  string.to_utf_codepoints(text) |> list.map(string.utf_codepoint_to_int)
}

fn plain_words(codes: List(Int)) -> List(String) {
  list.map(codes, fn(code) {
    case is_letter(code) {
      True -> code
      False -> 32
    }
  })
  |> list.filter_map(string.utf_codepoint)
  |> string.from_utf_codepoints
  |> string.lowercase
  |> string.replace("ё", "е")
  |> string.split(" ")
  |> list.filter(fn(word) { word != "" && !list.contains(small_words, word) })
}

type Kind {
  Small
  Capital
  Digit
  Other
}

/// Puts a space between the words of a name: `find Customer`, `PR Status`,
/// `OAuth2 Token`, but `APIs` is one. `run` counts the capital letters that end
/// at `before`. The result is in reverse.
fn parts(
  codes: List(Int),
  before: Kind,
  run: Int,
  seen: List(Int),
) -> List(Int) {
  case codes {
    [] -> seen
    [code, ..rest] -> {
      let this = kind(code)
      let starts =
        this == Capital
        && case before {
          Small | Digit -> True
          Capital -> run > 1 && word_follows(rest)
          Other -> False
        }
      let run = case this {
        Capital -> run + 1
        Small | Digit | Other -> 0
      }
      let seen = case starts {
        True -> [code, 32, ..seen]
        False -> [code, ..seen]
      }
      parts(rest, this, run, seen)
    }
  }
}

/// The `s` of `APIs` is no word, the `y` of `PRById` ends one.
fn word_follows(rest: List(Int)) -> Bool {
  case rest {
    [] -> False
    [next, ..after] ->
      kind(next) == Small
      && { next != 115 || list.first(after) |> result.map(kind) == Ok(Small) }
  }
}

fn kind(code: Int) -> Kind {
  case code {
    _ if code >= 48 && code <= 57 -> Digit
    _ if code >= 65 && code <= 90 -> Capital
    _ if code >= 97 && code <= 122 -> Small
    _ -> Other
  }
}

/// They stand in any text and say nothing about a tool.
const small_words = [
  "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "by", "for",
  "from", "with", "is", "it", "this", "that", "me", "my", "all", "и", "или", "в",
  "во", "на", "с", "со", "по", "для", "из", "от", "до", "о", "об", "к", "за",
  "не", "это", "мне", "мой", "все",
]

/// Digits and letters of any language. What is left out are spaces and marks:
/// ASCII, Latin-1, general punctuation up to the arrows and boxes, and those of
/// East Asia, also in full width.
fn is_letter(code: Int) -> Bool {
  kind(code) != Other
  || { code >= 0xC0 && code < 0x2000 && code != 0xD7 && code != 0xF7 }
  || { code >= 0x2C00 && code < 0x3000 }
  || { code > 0x303F && code < 0xFF00 }
  || { code > 0xFF65 }
}
