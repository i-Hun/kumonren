//// What a new version holds. A person's words stay: an automatic
//// writer adds to them and replaces only its own.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/set
import gleam/string
import wiki_page.{type Statement, Statement}

/// The original words. Only automatic facts can have a topic.
pub type Fact {
  Fact(
    text: String,
    source: String,
    by_person: Bool,
    topic: String,
    source_time: String,
  )
}

fn latest_by_topic(facts: List(Fact)) -> Dict(String, Fact) {
  list.fold(facts, dict.new(), fn(found, fact) {
    use <- bool.guard(fact.topic == "", found)
    case dict.get(found, fact.topic) {
      Ok(previous) ->
        case older(fact, previous) {
          True -> found
          False -> dict.insert(found, fact.topic, fact)
        }
      Error(Nil) -> dict.insert(found, fact.topic, fact)
    }
  })
}

fn correction(latest: Dict(String, Fact), fact: Fact) -> Option(Fact) {
  case dict.get(latest, fact.topic) {
    Ok(newer) if newer.text != fact.text -> Some(newer)
    _ -> None
  }
}

/// Resolve supersession before screening, retaining the original evidence.
pub fn current(facts: List(Fact)) -> List(Fact) {
  let latest = latest_by_topic(facts)
  list.filter(facts, fn(fact) { correction(latest, fact) == None })
}

/// Derive marks from the evidence in this version only. They never become
/// part of a quote, and erasing the newer source undoes the mark everywhere.
pub fn present(facts: List(Fact)) -> List(Statement) {
  let latest = latest_by_topic(facts)
  list.map(facts, fn(fact) {
    let text = case correction(latest, fact) {
      Some(newer) -> "[Superseded " <> date(newer.source) <> "] " <> fact.text
      None -> fact.text
    }
    Statement(text, fact.source, fact.by_person)
  })
}

fn date(source: String) -> String {
  string.slice(source, 0, 10)
}

// A memory can be scanned after a later correction. Compare UTC source
// times, not scan order. Legacy citations and exact ties still use sequence.
fn older(fact: Fact, prior: Fact) -> Bool {
  case fact.source_time, prior.source_time {
    "", _ | _, "" -> older_citation(fact.source, prior.source)
    one, two if one == two -> older_citation(fact.source, prior.source)
    one, two -> string.compare(one, two) == order.Lt
  }
}

fn older_citation(source: String, previous: String) -> Bool {
  case string.compare(date(source), date(previous)) {
    order.Lt -> True
    order.Gt -> False
    order.Eq -> {
      use <- bool.guard(
        !string.starts_with(string.drop_start(source, 11), "conversation:"),
        False,
      )
      case
        list.reverse(string.split(source, ":")),
        list.reverse(string.split(previous, ":"))
      {
        [a, ..one], [b, ..other] if one == other ->
          case int.parse(a), int.parse(b) {
            Ok(x), Ok(y) -> x < y
            _, _ -> False
          }
        _, _ -> False
      }
    }
  }
}

/// Keep independent citations even when their excerpts agree. A replay can
/// choose a different topic, but cannot add the same excerpt twice.
pub fn collected(current: List(Fact), fact: Fact) -> List(Fact) {
  let known =
    list.any(current, fn(one) {
      one.text == fact.text && { one.by_person || one.source == fact.source }
    })
  case known {
    True -> current
    False -> list.append(current, [fact])
  }
}

/// The statements after an automatic writer gave `given`. `withdrawn` are the
/// sources that a person changed or removed.
pub fn automatic(
  current: List(Fact),
  given: List(#(String, String)),
  withdrawn withdrawn: List(String),
) -> List(Fact) {
  let withdrawn = set.from_list(withdrawn)
  let kept =
    list.filter(current, fn(one) {
      one.by_person || set.contains(withdrawn, one.source)
    })
  let texts = set.from_list(list.map(kept, fn(one) { one.text }))
  let added =
    list.filter_map(given, fn(one) {
      let #(text, source) = one
      case set.contains(withdrawn, source) || set.contains(texts, text) {
        True -> Error(Nil)
        False ->
          Ok(Fact(text:, source:, by_person: False, topic: "", source_time: ""))
      }
    })
  list.append(kept, added)
}

/// The statements after a person saved `given`, and the sources that they
/// changed or removed with it. Match the text that was shown, but keep the
/// raw fact. Another quote of a withdrawn source is not a person's own words.
pub fn by_person(
  current: List(Fact),
  given: List(#(String, String)),
) -> #(List(Fact), List(String)) {
  let shown = present(current)
  let original =
    list.map2(shown, current, fn(one, fact) { #(#(one.text, one.source), fact) })
    |> dict.from_list
  let still = set.from_list(given)
  let withdrawn =
    list.filter_map(shown, fn(one) {
      case set.contains(still, #(one.text, one.source)) {
        True -> Error(Nil)
        False -> Ok(one.source)
      }
    })
    |> list.unique
  let statements =
    list.map(given, fn(one) {
      case dict.get(original, one) {
        Ok(fact) -> fact
        Error(Nil) ->
          Fact(one.0, one.1, by_person: True, topic: "", source_time: "")
      }
    })
  #(statements, withdrawn)
}
