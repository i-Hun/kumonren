//// The images and sizes that the operator offers besides the default ones. A
//// caller names them; only the operator says what a name stands for. Pure.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Image {
  Image(name: String, reference: String)
}

pub type Size {
  Size(name: String, cpus: Int, memory_mb: Int)
}

pub type Catalog {
  Catalog(images: List(Image), sizes: List(Size))
}

/// Names as a caller gives them. `None` asks for nothing.
pub type Choice {
  Choice(image: Option(String), size: Option(String))
}

/// A choice that the catalog holds.
pub type Asked {
  Asked(image: Option(Image), size: Option(Size))
}

/// The names that a sandbox was made with.
pub type Made {
  Made(image: Option(String), size: Option(String))
}

pub type Misfit {
  UnknownImage
  UnknownSize
  OtherImage
  OtherSize
}

/// The labels of a sandbox that keep the names it was made with.
pub const image_label = "kumonren.dev/image"

pub const size_label = "kumonren.dev/size"

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

const hex = "0123456789abcdef"

/// Short enough for a label of Kubernetes and of OpenShell.
const name_limit = 32

pub fn is_name(text: String) -> Bool {
  string.length(text) <= name_limit
  && is_made_of(text, name_characters)
  && !string.starts_with(text, "-")
  && !string.ends_with(text, "-")
}

/// `name=repository@sha256:<64 hex>` with commas between them. A tag could move
/// to another image, so only a digest is taken.
pub fn images(text: String) -> Result(List(Image), Nil) {
  entries(text, fn(name, reference) {
    case string.split(reference, "@sha256:") {
      [repository, digest] -> {
        let pinned =
          repository != ""
          && !string.contains(repository, " ")
          && string.length(digest) == 64
          && is_made_of(digest, hex)
        use <- bool.guard(!pinned, Error(Nil))
        Ok(Image(name, reference))
      }
      _ -> Error(Nil)
    }
  })
}

/// `name=cpus:megabytes of memory` with commas between them.
pub fn sizes(text: String) -> Result(List(Size), Nil) {
  entries(text, fn(name, limits) {
    use #(cpus, memory) <- result.try(string.split_once(limits, ":"))
    use cpus <- result.try(int.parse(cpus))
    use memory <- result.try(int.parse(memory))
    case cpus > 0 && memory > 0 {
      True -> Ok(Size(name, cpus, memory))
      False -> Error(Nil)
    }
  })
}

/// Both lists of the operator. The error says which one is wrong: `images` or
/// `sizes`.
pub fn read(
  images_text: String,
  sizes_text: String,
) -> Result(Catalog, String) {
  use images <- result.try(
    images(images_text) |> result.replace_error("images"),
  )
  use sizes <- result.map(sizes(sizes_text) |> result.replace_error("sizes"))
  Catalog(images:, sizes:)
}

/// The names of the images and of the sizes.
pub fn names(catalog: Catalog) -> #(List(String), List(String)) {
  #(
    list.map(catalog.images, fn(image) { image.name }),
    list.map(catalog.sizes, fn(size) { size.name }),
  )
}

pub fn resolve(catalog: Catalog, choice: Choice) -> Result(Asked, Misfit) {
  use image <- result.try(case choice.image {
    None -> Ok(None)
    Some(name) ->
      list.find(catalog.images, fn(image) { image.name == name })
      |> result.map(Some)
      |> result.replace_error(UnknownImage)
  })
  use size <- result.map(case choice.size {
    None -> Ok(None)
    Some(name) ->
      list.find(catalog.sizes, fn(size) { size.name == name })
      |> result.map(Some)
      |> result.replace_error(UnknownSize)
  })
  Asked(image:, size:)
}

/// Whether a sandbox that was made like this has what is asked for. What is not
/// asked for fits every sandbox, and no sandbox yet fits every choice.
pub fn fits(made: Option(Made), asked: Asked) -> Result(Nil, Misfit) {
  case made {
    None -> Ok(Nil)
    Some(made) -> {
      let image = option.map(asked.image, fn(image) { image.name })
      let size = option.map(asked.size, fn(size) { size.name })
      use <- bool.guard(image != None && image != made.image, Error(OtherImage))
      use <- bool.guard(size != None && size != made.size, Error(OtherSize))
      Ok(Nil)
    }
  }
}

fn entries(
  text: String,
  read: fn(String, String) -> Result(entry, Nil),
) -> Result(List(entry), Nil) {
  let parts =
    string.split(text, ",")
    |> list.map(string.trim)
    |> list.filter(fn(part) { part != "" })
  use pairs <- result.try(list.try_map(parts, string.split_once(_, "=")))
  let names = list.map(pairs, fn(pair) { pair.0 })
  use <- bool.guard(
    list.unique(names) != names || !list.all(names, is_name),
    Error(Nil),
  )
  list.try_map(pairs, fn(pair) { read(pair.0, pair.1) })
}

fn is_made_of(text: String, characters: String) -> Bool {
  text != ""
  && list.all(string.to_graphemes(text), string.contains(characters, _))
}
