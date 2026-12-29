//// What the operator offers: the images and sizes besides the default ones. A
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
pub type Resolved {
  Resolved(image: Option(Image), size: Option(Size))
}

/// A name that the operator does not list.
pub type Unknown {
  UnknownImage
  UnknownSize
}

/// An entry of a list that cannot be used.
pub type BadEntry {
  BadEntry
}

/// The list of the operator that cannot be used.
pub type BadList {
  BadImages
  BadSizes
}

/// The variable of the operator that holds the list.
pub fn variable(bad: BadList) -> String {
  case bad {
    BadImages -> "SANDBOX_IMAGES"
    BadSizes -> "SANDBOX_SIZES"
  }
}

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
pub fn images(text: String) -> Result(List(Image), BadEntry) {
  entries(text, fn(name, reference) {
    case string.split(reference, "@sha256:") {
      [repository, digest] -> {
        let pinned =
          repository != ""
          && !string.contains(repository, " ")
          && string.length(digest) == 64
          && is_made_of(digest, hex)
        use <- bool.guard(!pinned, Error(BadEntry))
        Ok(Image(name, reference))
      }
      _ -> Error(BadEntry)
    }
  })
}

/// `name=cpus:megabytes of memory` with commas between them.
pub fn sizes(text: String) -> Result(List(Size), BadEntry) {
  entries(text, fn(name, limits) {
    use #(cpus, memory) <- result.try(split(limits, ":"))
    use cpus <- result.try(number(cpus))
    use memory <- result.try(number(memory))
    case cpus > 0 && memory > 0 {
      True -> Ok(Size(name, cpus, memory))
      False -> Error(BadEntry)
    }
  })
}

/// Both lists of the operator.
pub fn read(
  images_text: String,
  sizes_text: String,
) -> Result(Catalog, BadList) {
  use images <- result.try(
    images(images_text) |> result.replace_error(BadImages),
  )
  use sizes <- result.map(sizes(sizes_text) |> result.replace_error(BadSizes))
  Catalog(images:, sizes:)
}

/// The names of the images and of the sizes.
pub fn names(catalog: Catalog) -> #(List(String), List(String)) {
  #(
    list.map(catalog.images, fn(image) { image.name }),
    list.map(catalog.sizes, fn(size) { size.name }),
  )
}

pub fn resolve(catalog: Catalog, choice: Choice) -> Result(Resolved, Unknown) {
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
  Resolved(image:, size:)
}

fn entries(
  text: String,
  read: fn(String, String) -> Result(entry, BadEntry),
) -> Result(List(entry), BadEntry) {
  let parts =
    string.split(text, ",")
    |> list.map(string.trim)
    |> list.filter(fn(part) { part != "" })
  use pairs <- result.try(list.try_map(parts, split(_, "=")))
  let names = list.map(pairs, fn(pair) { pair.0 })
  use <- bool.guard(
    list.unique(names) != names || !list.all(names, is_name),
    Error(BadEntry),
  )
  list.try_map(pairs, fn(pair) { read(pair.0, pair.1) })
}

fn split(text: String, at: String) -> Result(#(String, String), BadEntry) {
  string.split_once(text, at) |> result.replace_error(BadEntry)
}

fn number(text: String) -> Result(Int, BadEntry) {
  int.parse(text) |> result.replace_error(BadEntry)
}

fn is_made_of(text: String, characters: String) -> Bool {
  text != ""
  && list.all(string.to_graphemes(text), string.contains(characters, _))
}
