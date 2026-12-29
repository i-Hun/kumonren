defmodule Ffi.Pog do
  # `pog` hands a transaction its single connection and everybody else a pool.
  def joined({:single_connection, _}), do: true
  def joined({:pool, _}), do: false

  # `pgo` drops a checked out connection after five seconds unless told not to.
  def held({:pool, name}, work) do
    case :pgo.checkout(name, [{:timeout, :infinity}]) do
      {:ok, ref, conn} ->
        try do
          {:ok, work.({:single_connection, conn})}
        after
          :pgo.checkin(ref, conn)
        end

      {:error, _} ->
        {:error, nil}
    end
  end

  def connected(work, run) do
    key = make_ref()

    try do
      {:ok, run.(fn connection -> call(key, work, connection) end)}
    catch
      kind, reason ->
        case Process.get(key, {kind, reason, __STACKTRACE__}) do
          {:error, error, stack} -> convert(error, stack)
          {class, value, stack} -> :erlang.raise(class, value, stack)
        end
    after
      Process.delete(key)
    end
  end

  # A crash during pog's rollback can mask the original callback exception.
  defp call(key, work, connection) do
    work.(connection)
  catch
    kind, reason ->
      Process.put(key, {kind, reason, __STACKTRACE__})
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp convert(:function_clause, [{:pog_ffi, :convert_error, [socket], _} | _])
       when socket in [:einval, :econnreset, :enotconn, :epipe, :etimedout], do: {:error, nil}

  defp convert(
         %{
           gleam_error: :let_assert,
           module: "pog",
           function: "transaction_layer",
           message: "rollback exec failed",
           value: {:error, {:transaction_query_error, reason}}
         },
         [{:pog, _, _, _} | _]
       )
       when reason in [:query_timeout, :connection_unavailable],
       do: {:error, nil}

  defp convert(reason, stack), do: :erlang.raise(:error, reason, stack)
end

defmodule Ffi.Queue do
  @moduledoc false
  # Starts Oban and calls Gleam. The options of an instance lie in the
  # application environment, so no child specification or crash report shows them.

  def start(
        name,
        database,
        {:queue_plan, application_name, connections, rescue_after, rescue_every, look_every, pause},
        queues
      ) do
    options = %{
      address: Keyword.put(address(database), :parameters, application_name: application_name),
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
    :global.trans(
      {{__MODULE__, name}, self()},
      fn -> start_once(name, options, connections, oban) end,
      [node()]
    )
  end

  defp start_once(name, options, connections, oban) do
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

  # SimpleConnection keeps its initial options in the process dictionary.
  # Supply the password only at connect time, never in a crash report.
  def notifications(database, application_name) do
    with {:ok, _} <- Application.ensure_all_started(:postgrex) do
      options = address(database)
      password = Keyword.fetch!(options, :password)

      options
      |> Keyword.merge(
        password: nil,
        configure: &Keyword.put(&1, :password, password),
        parameters: [application_name: application_name]
      )
      |> Postgrex.Notifications.start_link()
    end
  end

  def listen(pid, channel) do
    case Postgrex.Notifications.listen(pid, channel) do
      {:ok, ref} -> {:ok, ref}
      {:eventually, _} -> {:error, :not_listening}
    end
  catch
    :exit, _ -> {:error, :not_listening}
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
    if timeout(job) == 0 do
      {:error, :expired_claim}
    else
      invoke(job, key, payload)
    end
  end

  defp invoke(job, key, payload) do
    {_remaining, run} = options(job).queues[job.queue]

    case run.({:queue_job, key, payload, job.attempt, job.max_attempts}) do
      :completed -> :ok
      {:repeat, reason} -> {:error, reason}
      {:stop, reason} -> {:cancel, reason}
    end
  end

  @impl true
  def timeout(job) do
    {remaining, _run} = options(job).queues[job.queue]
    remaining.(DateTime.diff(DateTime.utc_now(), job.attempted_at, :millisecond))
  end

  @impl true
  def backoff(job), do: options(job).pause.(job.attempt)

  defp options(job), do: Application.fetch_env!(:ffi, job.conf.name)
end

defmodule Ffi.Cron do
  @moduledoc false
  # The cron expressions of Oban, over seconds since 1970 read as a wall clock.

  def next_after(expression, seconds) do
    case Oban.Cron.Expression.parse(expression) do
      {:ok, %{reboot?: false} = cron} ->
        from = DateTime.from_unix!(seconds)
        {:ok, DateTime.to_unix(Oban.Cron.Expression.next_at(cron, from))}

      _ ->
        {:error, nil}
    end
  rescue
    _ -> {:error, nil}
  end
end
