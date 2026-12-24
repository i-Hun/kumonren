import gleam/option.{None, Some}
import gleam/string
import sandbox/catalog.{Asked, Choice, Image, Made, Size}

const digest = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

pub fn an_image_is_listed_by_its_digest_test() -> Nil {
  let reference = "registry:5000/tools@sha256:" <> digest
  assert catalog.images("data=" <> reference <> ",")
    == Ok([Image("data", reference)])
  assert catalog.images("") == Ok([])
  assert catalog.images("data=registry/tools:1.2") == Error(Nil)
  assert catalog.images("data=tools@sha256:abc") == Error(Nil)
  assert catalog.images("Data=" <> reference) == Error(Nil)
  assert catalog.images("-data=" <> reference) == Error(Nil)
  assert catalog.images(string.repeat("a", 33) <> "=" <> reference)
    == Error(Nil)
  assert catalog.images("a=" <> reference <> ",a=" <> reference) == Error(Nil)
}

pub fn a_size_is_processors_and_memory_test() -> Nil {
  assert catalog.sizes("small=1:512, large=4:8192")
    == Ok([Size("small", 1, 512), Size("large", 4, 8192)])
  assert catalog.sizes("large=4") == Error(Nil)
  assert catalog.sizes("large=0:512") == Error(Nil)
  assert catalog.sizes("large=1:much") == Error(Nil)
}

pub fn an_unknown_name_has_no_fallback_test() -> Nil {
  let offered = catalog.Catalog([Image("data", "a")], [Size("large", 4, 8)])
  assert catalog.resolve(offered, Choice(None, None)) == Ok(Asked(None, None))
  assert catalog.resolve(offered, Choice(Some("data"), Some("large")))
    == Ok(Asked(Some(Image("data", "a")), Some(Size("large", 4, 8))))
  assert catalog.resolve(offered, Choice(Some("ops"), None))
    == Error(catalog.UnknownImage)
  assert catalog.resolve(offered, Choice(None, Some("huge")))
    == Error(catalog.UnknownSize)
}

pub fn what_is_asked_for_has_to_be_what_the_sandbox_has_test() -> Nil {
  let asked = Asked(Some(Image("data", "a")), Some(Size("large", 4, 8)))
  assert catalog.fits(None, asked) == Ok(Nil)
  assert catalog.fits(Some(Made(Some("data"), Some("large"))), asked) == Ok(Nil)
  assert catalog.fits(Some(Made(None, Some("large"))), asked)
    == Error(catalog.OtherImage)
  assert catalog.fits(Some(Made(Some("data"), None)), asked)
    == Error(catalog.OtherSize)
  assert catalog.fits(Some(Made(Some("data"), None)), Asked(None, None))
    == Ok(Nil)
}
