import gleam/option.{None, Some}
import sandbox/domain.{Asked, AskedImage, AskedSize, Made}

pub fn what_is_asked_for_has_to_be_what_the_sandbox_has_test() -> Nil {
  let asked =
    Asked(Some(AskedImage("data", "a")), Some(AskedSize("large", 4, 8)))
  assert domain.fits(None, asked) == Ok(Nil)
  assert domain.fits(Some(Made(Some("data"), Some("large"))), asked) == Ok(Nil)
  assert domain.fits(Some(Made(None, Some("large"))), asked)
    == Error(domain.OtherImage)
  assert domain.fits(Some(Made(Some("data"), None)), asked)
    == Error(domain.OtherSize)
  assert domain.fits(Some(Made(Some("data"), None)), Asked(None, None))
    == Ok(Nil)
}
