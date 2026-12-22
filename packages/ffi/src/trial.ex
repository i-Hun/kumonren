defmodule Kumoren.Trial.Repo do
  use Ecto.Repo, otp_app: :ffi, adapter: Ecto.Adapters.Postgres
end

defmodule Kumoren.Trial do
  def adapter do
    true = Code.ensure_loaded?(Oban) and Code.ensure_loaded?(Ecto.Adapters.Postgres.Connection)
    inspect(Kumoren.Trial.Repo.__adapter__())
  end
end
