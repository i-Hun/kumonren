//// What every search engine must do, on a real PostgreSQL. An engine may return
//// records that fit badly, so the checks ask only for what must come first, what
//// must be there and what must not. The engine is emptied and used under its
//// name, so never give it one whose index somebody needs.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/result
import gleam/string
import memory
import memory/database
import memory/ports.{type Engine, Document, Query}
import memory/word_engine
import pog
import rights

const tea = "The kitchen on the third floor has green tea and coffee."

const trains = "The night train to Vienna leaves from platform nine."

const parrots = "Our parrot repeats every word that the visitors say."

pub fn check(database: pog.Connection, engine: Engine) -> Nil {
  documents(database, engine)
  scopes(database, engine)
  records(database, engine)
  changes(database, engine)
  order(database, engine)
  refusal(database, engine)
  revocation(database, engine)
  rebuilding(database, engine)
  let assert Ok(Nil) = engine.clear()
  Nil
}

fn ids(
  engine: Engine,
  text: String,
  scopes: List(String),
  limit: Int,
) -> List(String) {
  let assert Ok(found) = engine.search(Query(text:, scopes:, limit:))
  found
}

/// An engine may read the texts of the records, so every document has its
/// record.
fn documents(database: pog.Connection, engine: Engine) -> Nil {
  // Emptying an empty index is no error, and it stays usable.
  assert engine.clear() == Ok(Nil)
  assert engine.clear() == Ok(Nil)
  let person = database.someone(database)
  let scope = "person/" <> person
  assert ids(engine, "green tea", [scope], 50) == []
  let one = database.added(database, person, tea)
  let two = database.added(database, person, trains)
  let three = database.added(database, person, parrots)
  assert engine.remove([one]) == Ok(Nil)
  assert engine.put([
      Document(one, scope, tea),
      Document(two, scope, trains),
      Document(three, scope, parrots),
    ])
    == Ok(Nil)
  let assert [first, ..] = ids(engine, "night train to Vienna", [scope], 50)
  assert first == two
  let assert [first, ..] = ids(engine, "green tea and coffee", [scope], 50)
  assert first == one

  // The new text replaces the old one, and the record is there once.
  assert engine.remove([two]) == Ok(Nil)
  let assert Ok(Nil) =
    memory.correct(
      memory.postgres(database),
      person,
      None,
      record_id: one,
      text: trains,
    )
  assert engine.put([Document(one, scope, trains)]) == Ok(Nil)
  let found = ids(engine, "night train to Vienna", [scope], 50)
  let assert [first, ..] = found
  assert first == one
  assert list.unique(found) == found
  assert !list.contains(found, two)

  assert engine.remove([one, two]) == Ok(Nil)
  assert engine.remove([one]) == Ok(Nil)
  assert !list.contains(ids(engine, "night train", [scope], 50), one)
  assert ids(engine, "every word that visitors say", [scope], 50) == [three]
  assert engine.clear() == Ok(Nil)
  assert ids(engine, "every word that visitors say", [scope], 50) == []
}

fn scopes(database: pog.Connection, engine: Engine) -> Nil {
  let team = database.team(database)
  let #(ann_id, ben_id) = #(
    database.someone(database),
    database.someone(database),
  )
  let #(ann, ben) = #("person/" <> ann_id, "person/" <> ben_id)
  let team_scope = "team/" <> team.0
  let of_ann = database.added(database, ann_id, tea)
  let of_ben = database.added(database, ben_id, tea)
  let of_team =
    database.shared(
      database,
      team.1,
      database.added(database, team.1, tea),
      team,
    )
  assert engine.put([
      Document(of_ann, ann, tea),
      Document(of_ben, ben, tea),
      Document(of_team, team_scope, tea),
    ])
    == Ok(Nil)
  let search = fn(scopes) { ids(engine, "green tea and coffee", scopes, 50) }
  assert search([ann]) == [of_ann]
  assert search([ben]) == [of_ben]
  assert same(search([ann, team_scope]), [of_ann, of_team])
  assert search(["person/" <> database.fresh("p")]) == []
  // No scope is nothing, never everything.
  assert search([]) == []

  let many =
    list.repeat(Nil, 12)
    |> list.index_map(fn(_, index) {
      let text = tea <> " Shelf " <> int.to_string(index)
      Document(database.added(database, ben_id, text), ben, text)
    })
  assert engine.put(many) == Ok(Nil)
  let few = ids(engine, "green tea and coffee", [ben], 5)
  assert list.length(few) == 5
  assert list.unique(few) == few
}

fn same(one: List(String), other: List(String)) -> Bool {
  list.length(one) == list.length(other)
  && list.all(one, list.contains(other, _))
}

/// The ids that a person finds, after the index has caught up.
fn found(
  database: pog.Connection,
  engine: Engine,
  person: String,
  where: memory.Where,
  query: String,
) -> List(String) {
  let assert Ok(records) =
    memory.search(database, engine, person:, where:, query:, limit: 20)
  list.map(records, fn(record) { record.record_id })
}

fn updated(database: pog.Connection, engine: Engine) -> Nil {
  assert memory.update_index(database, engine) == Ok(memory.Updated([]))
}

fn records(database: pog.Connection, engine: Engine) -> Nil {
  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  let team = database.team(database)
  let other_team = database.team(database)
  let #(ann, ben) = #(
    database.member(database, team),
    database.member(database, team),
  )
  let eve = database.member(database, other_team)
  let own = database.added(database, ann, tea)
  let hidden = database.added(database, ben, tea)
  let source =
    database.added(database, ben, "Tea and coffee for the whole team.")
  let copy = database.shared(database, ben, source, team)
  updated(database, engine)

  let find = fn(person, where) {
    found(database, engine, person, where, "green tea and coffee")
  }
  assert same(find(ann, memory.Everywhere), [own, copy])
  assert same(find(ben, memory.Everywhere), [hidden, source, copy])
  assert find(ann, memory.InTeam(team.0)) == [copy]
  assert find(eve, memory.Everywhere) == []
  let gone = Error(memory.NotFound)
  let search = fn(person, where) {
    memory.search(
      database,
      engine,
      person:,
      where:,
      query: "green tea",
      limit: 5,
    )
  }
  assert search(eve, memory.InTeam(team.0)) == gone
  assert search(eve, memory.InTeam(database.fresh("t"))) == gone
  assert find(eve, memory.InTeam(other_team.0)) == []

  // Somebody who was shut out has no records any more.
  let assert Ok(Nil) = database.shut_out(database, ann)
  assert search(ann, memory.Everywhere) == gone
  assert search(ann, memory.InTeam(team.0)) == gone
}

fn changes(database: pog.Connection, engine: Engine) -> Nil {
  let ann = database.someone(database)
  let store = memory.postgres(database)
  let id = database.added(database, ann, tea)
  let other = database.added(database, ann, parrots)
  updated(database, engine)
  let assert Ok(Nil) =
    memory.correct(store, ann, None, record_id: id, text: trains)
  // Even before the index knows, nobody sees the old text.
  assert !list.contains(
    texts(database, engine, ann, "green tea and coffee"),
    tea,
  )
  updated(database, engine)
  let assert [first, ..] = texts(database, engine, ann, "night train to Vienna")
  assert first == trains
  assert !list.contains(
    texts(database, engine, ann, "green tea and coffee"),
    tea,
  )

  let assert Ok(Nil) = memory.delete(store, ann, None, record_id: id)
  let left = fn() {
    texts(database, engine, ann, "every word of the parrot and a night train")
  }
  assert left() == [parrots]
  updated(database, engine)
  assert left() == [parrots]
  // The entry is gone from the engine too, not only from the answer.
  assert ids(engine, "night train or parrot", ["person/" <> ann], 50) == [other]
}

fn texts(
  database: pog.Connection,
  engine: Engine,
  person: String,
  query: String,
) -> List(String) {
  let assert Ok(records) =
    memory.search(
      database,
      engine,
      person:,
      where: memory.Everywhere,
      query:,
      limit: 20,
    )
  database.texts(records)
}

/// Both records fit both questions, one of them much better.
fn order(database: pog.Connection, engine: Engine) -> Nil {
  let ann = database.someone(database)
  let kitchen = "The kitchen on the third floor has green tea and coffee."
  let train = "Coffee is sold on the night train to Vienna."
  let _ = database.added(database, ann, kitchen)
  let _ = database.added(database, ann, train)
  updated(database, engine)
  assert texts(database, engine, ann, "green tea and coffee in the kitchen")
    == [kitchen, train]
  assert texts(database, engine, ann, "coffee on the night train to Vienna")
    == [train, kitchen]
}

/// One record that the engine will never take, in the middle of a batch.
fn refusal(database: pog.Connection, engine: Engine) -> Nil {
  let picky = word_engine.refusing(engine, "unspeakable")
  let ann = database.someone(database)
  let store = memory.postgres(database)
  let correct = fn(id, text) {
    let assert Ok(Nil) = memory.correct(store, ann, None, record_id: id, text:)
    Nil
  }
  let question = "tea, trains and parrots"
  let gone = database.added(database, ann, "Nobody needs this any more.")
  let bad = database.added(database, ann, parrots)
  updated(database, picky)
  let first = database.added(database, ann, tea)
  correct(bad, "An unspeakable parrot")
  let last = database.added(database, ann, trains)
  let assert Ok(Nil) = memory.delete(store, ann, None, record_id: gone)
  assert memory.update_index(database, picky) == Ok(memory.Updated([bad]))
  let inside = fn() {
    list.filter([gone, bad, first, last], fn(id) {
      list.any([question, tea, trains, parrots], fn(text) {
        list.contains(ids(engine, text, ["person/" <> ann], 50), id)
      })
    })
  }
  // Not even the older text of the refused one is left.
  assert inside() == [first, last]
  assert found(database, picky, ann, memory.Everywhere, "green tea and coffee")
    |> list.contains(first)
  // It is refused once, and a build does not stop at it either.
  updated(database, picky)
  let assert Ok(Some(built)) = memory.rebuild_index(database, picky)
  assert built.refused == [bad]
  assert inside() == [first, last]
  updated(database, picky)
  correct(bad, parrots)
  updated(database, picky)
  assert inside() == [bad, first, last]
}

/// The index still names the record for the team when the member leaves.
fn revocation(database: pog.Connection, engine: Engine) -> Nil {
  let team = database.team(database)
  let #(ann, ben) = #(
    database.member(database, team),
    database.someone(database),
  )
  database.role(database, team, ben, Some(rights.Lead), 0)
  let source = database.added(database, ann, trains)
  let copy = database.shared(database, ann, source, team)
  updated(database, engine)
  let find = fn(where) {
    memory.search(
      database,
      engine,
      person: ben,
      where:,
      query: "night train to Vienna",
      limit: 5,
    )
  }
  let assert Ok([record]) = find(memory.Everywhere)
  assert record.record_id == copy
  let assert Ok([_]) = find(memory.InTeam(team.0))

  database.role(database, team, ben, None, 1)
  assert find(memory.Everywhere) == Ok([])
  assert find(memory.InTeam(team.0)) == Error(memory.NotFound)
  assert memory.correct(
      memory.postgres(database),
      ben,
      Some(team.0),
      record_id: copy,
      text: "remembered",
    )
    == Error(memory.NotFound)
}

fn rebuilding(database: pog.Connection, engine: Engine) -> Nil {
  let team = database.team(database)
  let #(ann, ben) = #(
    database.member(database, team),
    database.member(database, team),
  )
  let own = database.added(database, ann, tea)
  let copy = database.shared(database, ann, own, team)
  updated(database, engine)
  let answers = fn() {
    list.map([ann, ben], fn(person) {
      found(database, engine, person, memory.Everywhere, "green tea and coffee")
      |> list.sort(fn(one, other) {
        // The two texts are equal, so either may come first.
        case one == copy, other == copy {
          True, False -> order.Lt
          False, True -> order.Gt
          _, _ -> order.Eq
        }
      })
    })
  }
  let before = answers()
  assert before == [[copy, own], [copy]]
  let assert Ok(Some(built)) = memory.rebuild_index(database, engine)
  assert built.records >= 2
  assert built.refused == []
  assert answers() == before

  // The index of another engine is of no use to this one.
  let other = ports.Engine(..engine, name: "another")
  let search = fn(engine) {
    memory.search(
      database,
      engine,
      person: ann,
      where: memory.Everywhere,
      query: "green tea",
      limit: 5,
    )
  }
  assert search(other) == Error(memory.IndexNotReady)
  assert memory.update_index(database, other) == Ok(memory.NeedsRebuild)
  let assert Ok(Some(_)) = memory.rebuild_index(database, other)
  let assert Ok([_, ..]) = search(other)
  assert search(engine) == Error(memory.IndexNotReady)
  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  assert answers() == before
}

/// One setting chooses another engine, and `rebuild_index` gives it the index:
/// people find the same records, with the same rights. A hub that still has the
/// old setting finds that the index is not its own.
pub fn check_switch(
  database: pog.Connection,
  first: Engine,
  second: Engine,
) -> Nil {
  let team = database.team(database)
  let other_team = database.team(database)
  let #(ann, ben) = #(
    database.member(database, team),
    database.member(database, team),
  )
  let #(eve, gone) = #(
    database.member(database, other_team),
    database.member(database, team),
  )
  let own = database.added(database, ann, tea)
  let hidden = database.added(database, ben, "Ben drinks green tea and coffee.")
  let source =
    database.added(database, gone, "Tea and coffee for the whole team.")
  let copy = database.shared(database, gone, source, team)
  let assert Ok(Some(_)) = memory.rebuild_index(database, first)
  // Taken out of the team after the record was indexed for it.
  database.role(database, team, gone, None, 1)

  let search = fn(engine, person, where) {
    memory.search(
      database,
      engine,
      person:,
      where:,
      query: "green tea and coffee",
      limit: 20,
    )
    |> result.map(fn(records) {
      list.map(records, fn(record) { record.record_id })
      |> list.sort(string.compare)
    })
  }
  let answers = fn(engine) {
    list.flat_map([ann, ben, eve, gone], fn(person) {
      [
        search(engine, person, memory.Everywhere),
        search(engine, person, memory.InTeam(team.0)),
      ]
    })
  }
  let sorted = fn(ids) { Ok(list.sort(ids, string.compare)) }
  let refused = Error(memory.NotFound)
  let expected = [
    sorted([own, copy]),
    sorted([copy]),
    sorted([hidden, copy]),
    sorted([copy]),
    sorted([]),
    refused,
    sorted([source]),
    refused,
  ]
  assert answers(first) == expected
  assert search(second, ann, memory.Everywhere) == Error(memory.IndexNotReady)
  assert memory.update_index(database, second) == Ok(memory.NeedsRebuild)

  let held = fn() {
    let scopes = ["person/" <> ann, "person/" <> ben, "team/" <> team.0]
    first.search(Query("green tea and coffee", scopes, 50))
  }
  let assert Ok(Some(built)) = memory.rebuild_index(database, second)
  assert built.refused == []
  // As the command `rebuild-memory-index` does: nothing is left behind.
  assert memory.clear_index(first) == Ok(Nil)
  assert held() == Ok([])
  assert answers(second) == expected
  assert search(first, ann, memory.Everywhere) == Error(memory.IndexNotReady)
  assert memory.update_index(database, first) == Ok(memory.NeedsRebuild)
}
