import ffi
import gleeunit

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn elixir_package_is_built_test() {
  assert ffi.adapter() == "Ecto.Adapters.Postgres"
}
