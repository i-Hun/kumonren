//// What every search engine must do, on a real PostgreSQL. An engine may return
//// records that fit badly, so the checks ask only for what must come first, what
//// must be there and what must not. The engine is emptied and used under its
//// name, so never give it one whose index somebody needs.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import memory
import memory/db
import memory/ports.{type Engine, Document, Query}
import memory/word_engine
import pog
import rights

const tea = "The kitchen on the third floor has green tea and coffee."

const trains = "The night train to Vienna leaves from platform nine."

const parrots = "Our parrot repeats every word that the visitors say."

pub fn check(db: pog.Connection, engine: Engine) -> Nil {
  documents(engine)
  scopes(engine)
  records(db, engine)
  changes(db, engine)
  order(db, engine)
  refusal(db, engine)
  revocation(db, engine)
  rebuilding(db, engine)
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

fn documents(engine: Engine) -> Nil {
  // Emptying an empty index is no error, and it stays usable.
  assert engine.clear() == Ok(Nil)
  assert engine.clear() == Ok(Nil)
  let scope = "person/" <> db.fresh("p")
  assert ids(engine, "green tea", [scope], 50) == []
  let #(one, two, three) = #(db.fresh("m"), db.fresh("m"), db.fresh("m"))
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

fn scopes(engine: Engine) -> Nil {
  let #(ann, ben) = #("person/" <> db.fresh("p"), "person/" <> db.fresh("p"))
  let team = "team/" <> db.fresh("t")
  let #(of_ann, of_ben) = #(db.fresh("m"), db.fresh("m"))
  let of_team = db.fresh("m")
  assert engine.put([
      Document(of_ann, ann, tea),
      Document(of_ben, ben, tea),
      Document(of_team, team, tea),
    ])
    == Ok(Nil)
  let search = fn(scopes) { ids(engine, "green tea and coffee", scopes, 50) }
  assert search([ann]) == [of_ann]
  assert search([ben]) == [of_ben]
  assert same(search([ann, team]), [of_ann, of_team])
  assert search(["person/" <> db.fresh("p")]) == []
  // No scope is nothing, never everything.
  assert search([]) == []

  let many = list.repeat(Nil, 12) |> list.map(fn(_) { db.fresh("m") })
  assert engine.put(
      list.index_map(many, fn(id, index) {
        Document(id, ben, tea <> " Shelf " <> int.to_string(index))
      }),
    )
    == Ok(Nil)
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
  db: pog.Connection,
  engine: Engine,
  person: String,
  where: memory.Where,
  query: String,
) -> List(String) {
  let assert Ok(records) =
    memory.search(db, engine, person:, where:, query:, limit: 20)
  list.map(records, fn(record) { record.record_id })
}

fn updated(db: pog.Connection, engine: Engine) -> Nil {
  assert memory.update_index(db, engine) == Ok(memory.Updated([]))
}

fn records(db: pog.Connection, engine: Engine) -> Nil {
  let assert Ok(Some(_)) = memory.rebuild_index(db, engine)
  let team = db.team(db)
  let other_team = db.team(db)
  let #(ann, ben) = #(db.member(db, team), db.member(db, team))
  let eve = db.member(db, other_team)
  let own = db.added(db, ann, tea)
  let hidden = db.added(db, ben, tea)
  let source = db.added(db, ben, "Tea and coffee for the whole team.")
  let copy = db.shared(db, ben, source, team)
  updated(db, engine)

  let find = fn(person, where) {
    found(db, engine, person, where, "green tea and coffee")
  }
  assert same(find(ann, memory.Everywhere), [own, copy])
  assert same(find(ben, memory.Everywhere), [hidden, source, copy])
  assert find(ann, memory.InTeam(team.0)) == [copy]
  assert find(eve, memory.Everywhere) == []
  let gone = Error(memory.NotFound)
  let search = fn(person, where) {
    memory.search(db, engine, person:, where:, query: "green tea", limit: 5)
  }
  assert search(eve, memory.InTeam(team.0)) == gone
  assert search(eve, memory.InTeam(db.fresh("t"))) == gone
  assert find(eve, memory.InTeam(other_team.0)) == []

  // Somebody who was shut out has no records any more.
  let assert Ok(Nil) = db.shut_out(db, ann)
  assert search(ann, memory.Everywhere) == gone
  assert search(ann, memory.InTeam(team.0)) == gone
}

fn changes(db: pog.Connection, engine: Engine) -> Nil {
  let ann = db.someone(db)
  let store = memory.postgres(db)
  let id = db.added(db, ann, tea)
  let other = db.added(db, ann, parrots)
  updated(db, engine)
  let assert Ok(Nil) =
    memory.correct(store, ann, None, record_id: id, text: trains)
  // Even before the index knows, nobody sees the old text.
  assert !list.contains(texts(db, engine, ann, "green tea and coffee"), tea)
  updated(db, engine)
  let assert [first, ..] = texts(db, engine, ann, "night train to Vienna")
  assert first == trains
  assert !list.contains(texts(db, engine, ann, "green tea and coffee"), tea)

  let assert Ok(Nil) = memory.delete(store, ann, None, record_id: id)
  let left = fn() {
    texts(db, engine, ann, "every word of the parrot and a night train")
  }
  assert left() == [parrots]
  updated(db, engine)
  assert left() == [parrots]
  // The entry is gone from the engine too, not only from the answer.
  assert ids(engine, "night train or parrot", ["person/" <> ann], 50) == [other]
}

fn texts(
  db: pog.Connection,
  engine: Engine,
  person: String,
  query: String,
) -> List(String) {
  let assert Ok(records) =
    memory.search(
      db,
      engine,
      person:,
      where: memory.Everywhere,
      query:,
      limit: 20,
    )
  db.texts(records)
}

/// Both records fit both questions, one of them much better.
fn order(db: pog.Connection, engine: Engine) -> Nil {
  let ann = db.someone(db)
  let kitchen = "The kitchen on the third floor has green tea and coffee."
  let train = "Coffee is sold on the night train to Vienna."
  let _ = db.added(db, ann, kitchen)
  let _ = db.added(db, ann, train)
  updated(db, engine)
  assert texts(db, engine, ann, "green tea and coffee in the kitchen")
    == [kitchen, train]
  assert texts(db, engine, ann, "coffee on the night train to Vienna")
    == [train, kitchen]
}

/// One record that the engine will never take, in the middle of a batch.
fn refusal(db: pog.Connection, engine: Engine) -> Nil {
  let picky = word_engine.refusing(engine, "unspeakable")
  let ann = db.someone(db)
  let store = memory.postgres(db)
  let correct = fn(id, text) {
    let assert Ok(Nil) = memory.correct(store, ann, None, record_id: id, text:)
    Nil
  }
  let question = "tea, trains and parrots"
  let gone = db.added(db, ann, "Nobody needs this any more.")
  let bad = db.added(db, ann, parrots)
  updated(db, picky)
  let first = db.added(db, ann, tea)
  correct(bad, "An unspeakable parrot")
  let last = db.added(db, ann, trains)
  let assert Ok(Nil) = memory.delete(store, ann, None, record_id: gone)
  assert memory.update_index(db, picky) == Ok(memory.Updated([bad]))
  let inside = fn() {
    list.filter([gone, bad, first, last], fn(id) {
      list.any([question, tea, trains, parrots], fn(text) {
        list.contains(ids(engine, text, ["person/" <> ann], 50), id)
      })
    })
  }
  // Not even the older text of the refused one is left.
  assert inside() == [first, last]
  assert found(db, picky, ann, memory.Everywhere, "green tea and coffee")
    |> list.contains(first)
  // It is refused once, and a build does not stop at it either.
  updated(db, picky)
  let assert Ok(Some(built)) = memory.rebuild_index(db, picky)
  assert built.refused == [bad]
  assert inside() == [first, last]
  updated(db, picky)
  correct(bad, parrots)
  updated(db, picky)
  assert inside() == [bad, first, last]
}

/// The index still names the record for the team when the member leaves.
fn revocation(db: pog.Connection, engine: Engine) -> Nil {
  let team = db.team(db)
  let #(ann, ben) = #(db.member(db, team), db.someone(db))
  db.role(db, team, ben, Some(rights.Lead), 0)
  let source = db.added(db, ann, trains)
  let copy = db.shared(db, ann, source, team)
  updated(db, engine)
  let find = fn(where) {
    memory.search(
      db,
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

  db.role(db, team, ben, None, 1)
  assert find(memory.Everywhere) == Ok([])
  assert find(memory.InTeam(team.0)) == Error(memory.NotFound)
  assert memory.correct(
      memory.postgres(db),
      ben,
      Some(team.0),
      record_id: copy,
      text: "remembered",
    )
    == Error(memory.NotFound)
}

fn rebuilding(db: pog.Connection, engine: Engine) -> Nil {
  let team = db.team(db)
  let #(ann, ben) = #(db.member(db, team), db.member(db, team))
  let own = db.added(db, ann, tea)
  let copy = db.shared(db, ann, own, team)
  updated(db, engine)
  let answers = fn() {
    list.map([ann, ben], fn(person) {
      found(db, engine, person, memory.Everywhere, "green tea and coffee")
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
  let assert Ok(Some(built)) = memory.rebuild_index(db, engine)
  assert built.records >= 2
  assert built.refused == []
  assert answers() == before

  // The index of another engine is of no use to this one.
  let other = ports.Engine(..engine, name: "another")
  let search = fn(engine) {
    memory.search(
      db,
      engine,
      person: ann,
      where: memory.Everywhere,
      query: "green tea",
      limit: 5,
    )
  }
  assert search(other) == Error(memory.IndexNotReady)
  assert memory.update_index(db, other) == Ok(memory.NeedsRebuild)
  let assert Ok(Some(_)) = memory.rebuild_index(db, other)
  let assert Ok([_, ..]) = search(other)
  assert search(engine) == Error(memory.IndexNotReady)
  let assert Ok(Some(_)) = memory.rebuild_index(db, engine)
  assert answers() == before
}
