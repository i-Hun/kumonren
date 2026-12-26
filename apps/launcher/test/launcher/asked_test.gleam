import gleam/option.{None, Some}
import launcher/asked
import offers
import sandbox

const offered =
  offers.Catalog(
    [offers.Image("data", "tools@sha256:a")],
    [offers.Size("large", 4, 8192)],
  )

pub fn a_name_becomes_what_the_operator_says_it_stands_for_test() -> Nil {
  assert asked.resolve(offered, image: Some("data"), size: Some("large"))
    == Ok(sandbox.asked(
      image: Some(#("data", "tools@sha256:a")),
      size: Some(#("large", 4, 8192)),
    ))
  assert asked.resolve(offered, image: None, size: None)
    == Ok(sandbox.asked(image: None, size: None))
}

pub fn a_name_that_is_not_listed_is_refused_test() -> Nil {
  assert asked.resolve(offered, image: Some("ops"), size: None)
    == Error(sandbox.UnknownImage)
  assert asked.resolve(offered, image: None, size: Some("huge"))
    == Error(sandbox.UnknownSize)
}
