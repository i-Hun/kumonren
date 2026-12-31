//// Rules of the registry, without a database.

import gleam/option.{type Option, None, Some}
import gleam/time/timestamp
import registry/domain.{
  Done, Draft, InReview, Keep, Place, Publish, Published, Reject, Rejected,
  Repeated, Replace, Start, Submit,
}

fn stored(number: Int, state: domain.State, body: String) -> domain.Version {
  domain.Version(
    number:,
    state:,
    sha256: digest(body),
    author: "ann",
    changed_by: "bob",
    changed_at: timestamp.from_unix_seconds(0),
  )
}

fn save(
  versions: List(domain.Version),
  number: Int,
  body: String,
  seen: Option(String),
) -> Result(domain.Save, domain.Refusal) {
  let assert Ok(text) = domain.text(body)
  domain.save(versions, number:, text:, seen:)
}

fn digest(body: String) -> String {
  let assert Ok(text) = domain.text(body)
  domain.sha256(text)
}

pub fn a_digest_is_sha256_in_hex_test() -> Nil {
  assert digest("a")
    == "ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb"
}

pub fn a_new_version_takes_the_next_number_test() -> Nil {
  assert save([], 1, "a", None) == Ok(Start)
  assert save([], 2, "a", None) == Error(domain.VersionNotNext(1))
  let versions = [stored(1, Published, "a"), stored(2, Rejected, "b")]
  assert save(versions, 3, "c", None) == Ok(Start)
  assert save(versions, 5, "c", None) == Error(domain.VersionNotNext(3))
  // A version in review does not stop work on the next one.
  assert save([stored(1, InReview, "a")], 2, "b", None) == Ok(Start)
}

pub fn a_record_has_one_draft_test() -> Nil {
  let versions = [stored(1, Published, "a"), stored(2, Draft, "b")]
  assert save(versions, 3, "c", None) == Error(domain.DraftExists(2))
  assert save(versions, 2, "c", None) == Error(domain.DraftExists(2))
  assert save(versions, 2, "b", None) == Ok(Keep)
}

pub fn a_draft_changes_only_from_the_text_that_was_seen_test() -> Nil {
  let versions = [stored(1, Draft, "a")]
  assert save(versions, 1, "b", Some(digest("a"))) == Ok(Replace)
  assert save(versions, 1, "c", Some(digest("b"))) == Error(domain.TextChanged)
  // The answer to the first save was lost.
  assert save(versions, 1, "a", Some(digest("z"))) == Ok(Keep)
  assert save(versions, 2, "b", Some(digest("a"))) == Error(domain.NotFound)
}

pub fn only_a_draft_can_be_saved_test() -> Nil {
  let try = fn(state) {
    save([stored(1, state, "a")], 1, "a", Some(digest("a")))
  }
  assert try(InReview) == Error(domain.WrongState(InReview))
  assert try(Published) == Error(domain.WrongState(Published))
  assert try(Rejected) == Error(domain.WrongState(Rejected))
}

pub fn steps_go_only_forward_test() -> Nil {
  let try = fn(state, step) {
    domain.advance(
      [stored(1, state, "a")],
      number: 1,
      sha256: digest("a"),
      step:,
    )
  }
  assert try(Draft, Submit) == Ok(Done)
  assert try(Draft, Publish) == Error(domain.WrongState(Draft))
  assert try(Draft, Reject) == Error(domain.WrongState(Draft))
  assert try(InReview, Submit) == Ok(Repeated)
  assert try(InReview, Publish) == Ok(Done)
  assert try(InReview, Reject) == Ok(Done)
  assert try(Published, Submit) == Error(domain.WrongState(Published))
  assert try(Published, Publish) == Ok(Repeated)
  assert try(Published, Reject) == Error(domain.WrongState(Published))
  assert try(Rejected, Submit) == Error(domain.WrongState(Rejected))
  assert try(Rejected, Publish) == Error(domain.WrongState(Rejected))
  assert try(Rejected, Reject) == Ok(Repeated)
}

pub fn a_step_names_the_text_that_was_seen_test() -> Nil {
  let versions = [stored(1, InReview, "b")]
  assert domain.advance(versions, number: 1, sha256: digest("a"), step: Publish)
    == Error(domain.TextChanged)
  assert domain.advance(versions, number: 2, sha256: digest("b"), step: Publish)
    == Error(domain.NotFound)
}

pub fn one_version_is_in_review_test() -> Nil {
  let versions = [stored(1, InReview, "a"), stored(2, Draft, "b")]
  assert domain.advance(versions, number: 2, sha256: digest("b"), step: Submit)
    == Error(domain.ReviewBusy(1))
}

fn move(
  place: Option(domain.Place),
  version: Int,
  seen: Int,
) -> Result(domain.Outcome, domain.Refusal) {
  let versions = [
    stored(1, Published, "a"),
    stored(2, Published, "b"),
    stored(3, Rejected, "c"),
    stored(4, InReview, "d"),
    stored(5, Draft, "e"),
  ]
  domain.move(versions, place, version:, seen:, person: "ann")
}

pub fn a_label_points_only_at_a_published_version_test() -> Nil {
  assert move(None, 1, 0) == Ok(Done)
  assert move(None, 3, 0) == Error(domain.WrongState(Rejected))
  assert move(None, 4, 0) == Error(domain.WrongState(InReview))
  assert move(None, 5, 0) == Error(domain.WrongState(Draft))
  assert move(None, 6, 0) == Error(domain.NotFound)
}

pub fn a_label_moves_only_from_the_place_that_was_seen_test() -> Nil {
  let place = fn(move, version, moved_by) {
    Some(Place(move:, version:, moved_by:))
  }
  assert move(place(7, 2, "bob"), 1, 7) == Ok(Done)
  assert move(place(7, 1, "bob"), 1, 7) == Ok(Repeated)
  // The answer to the same move of the same person was lost.
  assert move(place(8, 1, "ann"), 1, 7) == Ok(Repeated)
  // Somebody else was faster, even to the same version.
  assert move(place(8, 1, "bob"), 1, 7) == Error(domain.LabelMoved)
  assert move(place(8, 2, "ann"), 1, 7) == Error(domain.LabelMoved)
  // The label went to another version and came back.
  assert move(place(9, 1, "ann"), 1, 7) == Error(domain.LabelMoved)
  assert move(place(1, 2, "bob"), 1, 0) == Error(domain.LabelMoved)
  assert move(None, 1, 3) == Error(domain.LabelMoved)
}
