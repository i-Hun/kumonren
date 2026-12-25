import gleam/bit_array
import gleam/int
import gleam/list
import gleam/string
import images/domain
import images/keep_image/handler.{New, There}
import images/ports.{type Store, Store}

const png = <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3>>

/// A turn with these images that takes one more.
fn holding(names: List(String)) -> Store {
  Store(names: fn(_) { Ok(names) }, add: fn(_, _, _) { Ok(Nil) })
}

/// The test fails when the handler asks for anything.
fn untouched() -> Store {
  Store(names: fn(_) { panic as "names" }, add: fn(_, _, _) { panic as "add" })
}

fn names(count: Int) -> List(String) {
  list.repeat(Nil, count)
  |> list.index_map(fn(_, index) { domain.sha256(<<index:32>>) })
}

pub fn the_first_bytes_name_the_type_test() -> Nil {
  use #(content, media_type) <- list.each([
    #(png, "image/png"),
    #(<<0xFF, 0xD8, 0xFF, 0xE0>>, "image/jpeg"),
    #(<<"GIF87a":utf8>>, "image/gif"),
    #(<<"GIF89a":utf8, 0>>, "image/gif"),
    #(<<"RIFF":utf8, 1, 2, 3, 4, "WEBPVP8 ":utf8>>, "image/webp"),
  ])
  let assert Ok(New(image)) = handler.check(holding([]), turn_id: "t", content:)
  assert image.media_type == media_type
  assert image.content == content
  assert image.sha256 == domain.sha256(content)
}

pub fn what_is_no_image_is_refused_before_the_store_test() -> Nil {
  use content <- list.each([
    <<>>,
    <<"chart.png":utf8>>,
    <<"<svg/>":utf8>>,
    <<0x89, 0x50, 0x4E, 0x47>>,
    <<"RIFF":utf8, 1, 2, 3, 4, "WAVE":utf8>>,
    <<" ":utf8, png:bits>>,
  ])
  assert handler.check(untouched(), turn_id: "t", content:)
    == Error(handler.NotAnImage)
}

pub fn the_size_has_a_limit_test() -> Nil {
  let room = domain.byte_limit - bit_array.byte_size(png)
  let largest = <<png:bits, 0:size({ room * 8 })>>
  let assert Ok(_) = handler.check(holding([]), turn_id: "t", content: largest)
  assert handler.check(untouched(), turn_id: "t", content: <<largest:bits, 0>>)
    == Error(handler.TooLarge)
}

pub fn a_full_turn_takes_only_what_it_has_test() -> Nil {
  let almost = names(domain.turn_limit - 1)
  let full = holding(names(domain.turn_limit))
  let assert Ok(New(image)) =
    handler.check(holding(almost), turn_id: "t", content: png)
  assert handler.check(full, turn_id: "t", content: png)
    == Error(handler.TooMany)
  let having =
    Store(..untouched(), names: fn(_) { Ok([image.sha256, ..almost]) })
  assert handler.check(having, turn_id: "t", content: png) == Ok(There(image))
}

/// Others wrote while the content went into the bucket.
pub fn the_second_look_decides_test() -> Nil {
  let keep = fn(store, image) {
    handler.keep(store, turn_id: "t", image:, object: "o")
  }
  let assert Ok(New(image)) =
    handler.check(holding([]), turn_id: "t", content: png)
  assert keep(holding([]), image) == Ok(image)
  let full = Store(..untouched(), names: fn(_) { Ok(names(domain.turn_limit)) })
  assert keep(full, image) == Error(handler.TooMany)
  let having = Store(..untouched(), names: fn(_) { Ok([image.sha256]) })
  assert keep(having, image) == Ok(image)
}

pub fn a_failure_of_the_store_is_named_test() -> Nil {
  let assert Ok(New(image)) =
    handler.check(holding([]), turn_id: "t", content: png)
  use error <- list.each([
    ports.StoreUnavailable,
    ports.StoreDefect("no table"),
  ])
  let reading = Store(..untouched(), names: fn(_) { Error(error) })
  assert handler.check(reading, turn_id: "t", content: png)
    == Error(handler.NotStored(error))
  let writing = Store(..holding([]), add: fn(_, _, _) { Error(error) })
  assert handler.keep(writing, turn_id: "t", image:, object: "o")
    == Error(handler.NotStored(error))
}

pub fn a_name_is_a_digest_test() -> Nil {
  let name = domain.sha256(png)
  assert domain.is_name(name)
  use text <- list.each([
    "",
    string.uppercase(name),
    string.drop_end(name, 1),
    name <> "0",
    string.drop_end(name, 1) <> "/",
    int.to_string(1),
  ])
  assert !domain.is_name(text)
}
