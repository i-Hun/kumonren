import gleam/bit_array
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/string
import images
import images/domain
import objects
import pog

const png = <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3>>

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
  assert domain.prepare(content)
    == Ok(domain.Image(domain.sha256(content), media_type, content))
}

pub fn what_is_no_image_is_refused_test() -> Nil {
  use content <- list.each([
    <<>>,
    <<"chart.png":utf8>>,
    <<"<svg/>":utf8>>,
    <<0x89, 0x50, 0x4E, 0x47>>,
    <<"RIFF":utf8, 1, 2, 3, 4, "WAVE":utf8>>,
    <<" ":utf8, png:bits>>,
  ])
  assert domain.prepare(content) == Error(domain.NotAnImage)
}

pub fn invalid_images_are_refused_even_when_postgres_is_unavailable_test() -> Nil {
  let database = pog.named_connection(process.new_name("no_images_pool"))
  let bucket = objects.in_memory()
  assert images.upload(database, bucket, turn_id: "t", content: <<1>>)
    == Error(images.NotAnImage)
}

pub fn the_size_has_a_limit_test() -> Nil {
  let room = domain.byte_limit - bit_array.byte_size(png)
  let largest = <<png:bits, 0:size({ room * 8 })>>
  let assert Ok(_) = domain.prepare(largest)
  assert domain.prepare(<<largest:bits, 0>>) == Error(domain.TooLarge)
}

pub fn a_full_turn_takes_only_what_it_has_test() -> Nil {
  let almost = names(domain.turn_limit - 1)
  let assert Ok(image) = domain.prepare(png)
  assert domain.placement(image, almost) == Ok(domain.New(image))
  assert domain.placement(image, names(domain.turn_limit))
    == Error(domain.TooMany)
  assert domain.placement(image, [image.sha256, ..almost])
    == Ok(domain.There(image))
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
