import gleam/option.{None, Some}
import gleam/string
import gleeunit
import offers.{Choice, Image, Resolved, Size}

const digest = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn an_image_is_listed_by_its_digest_test() -> Nil {
  let reference = "registry:5000/tools@sha256:" <> digest
  assert offers.images("data=" <> reference <> ",")
    == Ok([Image("data", reference)])
  assert offers.images("") == Ok([])
  assert offers.images("data=registry/tools:1.2") == Error(offers.BadEntry)
  assert offers.images("data=tools@sha256:abc") == Error(offers.BadEntry)
  assert offers.images("Data=" <> reference) == Error(offers.BadEntry)
  assert offers.images("-data=" <> reference) == Error(offers.BadEntry)
  assert offers.images(string.repeat("a", 33) <> "=" <> reference)
    == Error(offers.BadEntry)
  assert offers.images("a=" <> reference <> ",a=" <> reference)
    == Error(offers.BadEntry)
}

pub fn a_size_is_processors_and_memory_test() -> Nil {
  assert offers.sizes("small=1:512, large=4:8192")
    == Ok([Size("small", 1, 512), Size("large", 4, 8192)])
  assert offers.sizes("large=4") == Error(offers.BadEntry)
  assert offers.sizes("large=0:512") == Error(offers.BadEntry)
  assert offers.sizes("large=1:much") == Error(offers.BadEntry)
}

pub fn an_unknown_name_has_no_fallback_test() -> Nil {
  let offered = offers.Catalog([Image("data", "a")], [Size("large", 4, 8)])
  assert offers.resolve(offered, Choice(None, None)) == Ok(Resolved(None, None))
  assert offers.resolve(offered, Choice(Some("data"), Some("large")))
    == Ok(Resolved(Some(Image("data", "a")), Some(Size("large", 4, 8))))
  assert offers.resolve(offered, Choice(Some("ops"), None))
    == Error(offers.UnknownImage)
  assert offers.resolve(offered, Choice(None, Some("huge")))
    == Error(offers.UnknownSize)
}
