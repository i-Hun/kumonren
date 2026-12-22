defmodule Ffi.Queue do
  @moduledoc false
  # Starts Oban and calls Gleam. The options of an instance lie in the
  # application environment, so no child specification or crash report shows them.

  def start(
        name,
        database,
        {:queue_plan, connections, rescue_after, rescue_every, look_every, pause},
        queues
      ) do
    options = %{
      address: address(database),
      pause: pause,
      queues: Map.new(queues, fn {:queue, queue, limit, run} -> {queue, {limit, run}} end)
    }

    oban = [
      name: name,
      repo: Ffi.Queue.Repo,
      get_dynamic_repo: fn -> name end,
      prefix: "jobs",
      queues: for({:queue, queue, _, _} <- queues, do: {String.to_atom(queue), 1}),
      stager: [interval: look_every],
      lifeline: [rescue_after: rescue_after, interval: rescue_every]
    ]

    # The options of a running instance must survive a second start of its name.
    with {:ok, _} <- Application.ensure_all_started([:oban, :postgrex]),
         :ok <- free(name) do
      Application.put_env(:ffi, name, options)
      children = [{Ffi.Queue.Repo, name: name, pool_size: connections}, {Oban, oban}]
      Supervisor.start_link(children, strategy: :rest_for_one)
    end
  end

  defp free(name) do
    if Process.whereis(name), do: {:error, {:already_started, name}}, else: :ok
  end

  defp address({:queue_database, host, port, name, user, password, tls}) do
    login = [username: user, password: password, ssl: ssl(tls)]
    [hostname: host, port: port, database: name] ++ login
  end

  defp ssl(:tls_verified), do: true
  defp ssl(:tls_unverified), do: [verify: :verify_none]
  defp ssl(:tls_off), do: false
end

defmodule Ffi.Queue.Repo do
  @moduledoc false
  use Ecto.Repo, otp_app: :ffi, adapter: Ecto.Adapters.Postgres

  # The listener of Oban asks for the configuration without naming the instance.
  # The address and the password are added only when a connection is made.
  @impl true
  def init(_type, config) do
    name = config[:name] || get_dynamic_repo()
    {:ok, Keyword.put(config, :configure, {__MODULE__, :address, [name]})}
  end

  def address(options, name) do
    Keyword.merge(options, Application.fetch_env!(:ffi, name).address)
  end
end

defmodule Ffi.Queue.Worker do
  @moduledoc false
  use Oban.Worker

  @impl true
  def perform(%{args: %{"key" => key, "payload" => payload}} = job) do
    {_limit, run} = options(job).queues[job.queue]

    case run.({:queue_job, key, payload, job.attempt, job.max_attempts}) do
      :completed -> :ok
      {:repeat, reason} -> {:error, reason}
      {:stop, reason} -> {:cancel, reason}
    end
  end

  @impl true
  def timeout(job), do: options(job).queues[job.queue] |> elem(0)

  @impl true
  def backoff(job), do: options(job).pause.(job.attempt)

  defp options(job), do: Application.fetch_env!(:ffi, job.conf.name)
end

