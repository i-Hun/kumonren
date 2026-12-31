defmodule Ffi.Terminal do
  @moduledoc false
  def redirected_input(), do: :proplists.get_value(:stdin, :io.getopts()) == false

  def open() do
    # The normal file server fills a read buffer before returning a byte.
    case :file.open(~c"/dev/tty", [:read, :raw, :binary]) do
      {:ok, tty} -> {:ok, tty}
      {:error, _} -> {:error, :unavailable}
    end
  end

  def read(tty) do
    case :file.read(tty, 1) do
      {:ok, <<byte>>} -> {:ok, byte}
      :eof -> {:error, :unavailable}
      {:error, _} -> {:error, :unavailable}
    end
  end
  # A blocked read on the reader's descriptor must not block the writer.
  def write(text) do
    case :file.write_file(~c"/dev/tty", text) do
      :ok -> {:ok, nil}
      {:error, _} -> {:error, :unavailable}
    end
  end

  # In raw mode of the shell nothing typed is echoed (OTP 28).
  def secret(prompt) do
    case :shell.start_interactive({:noshell, :raw}) do
      :ok ->
        try do
          IO.write(prompt)
          typed([])
        after
          :shell.start_interactive({:noshell, :cooked})
          IO.write("\n")
        end

      {:error, _} ->
        {:error, :unavailable}
    end
  end
  # Ctrl-C and Ctrl-D give up; a backspace takes the last character back.
  defp typed(line) do
    case IO.getn("", 1) do
      char when char in ["\r", "\n"] -> {:ok, line |> Enum.reverse() |> Enum.join()}
      char when char in [<<3>>, <<4>>] -> {:error, :unavailable}
      char when char in [<<8>>, <<127>>] -> typed(Enum.drop(line, 1))
      char when is_binary(char) -> typed([char | line])
      _ -> {:error, :unavailable}
    end
  end
  def worker_send(port, data), do: (try do Port.command(port, data, [:nosuspend]) rescue ArgumentError -> false end)
  def worker(path) do
    {:ok, Port.open({:spawn_executable, ~c"/usr/bin/env"}, [:binary, :exit_status, {:packet, 4}, args: [~c"-i", ~c"PATH=/usr/bin:/bin", path]])}
  rescue
    _ in [ArgumentError, ErlangError] -> {:error, :unavailable}
  end
  # Port children have no controlling tty; keep the parent's tty on stdin.
  def settings(args, fold) do
    with {:ok, port} <- start("/bin/sh", ["-c", ~S(exec stty "$@" >&4 2>&4), "stty" | args], [:nouse_stdio]),
      do: collect(port, <<>>, fold)
  end
  def run(path, args, state, fold) do
    case start(path, args) do
      {:ok, port} -> collect(port, state, fold)
      {:error, reason} -> {:error, reason}
    end
  end
  defp start(path, args, io \\ [:stderr_to_stdout]) do
    {:ok, Port.open({:spawn_executable, path}, [:binary, :exit_status, {:args, args} | io])}
  rescue
    ArgumentError -> {:error, :unavailable}
    ErlangError -> {:error, :unavailable}
  end
  defp collect(port, state, fold) do
    receive do
      {^port, {:data, bytes}} -> collect(port, fold.(state, bytes), fold)
      {^port, {:exit_status, status}} -> {:ok, {status, state}}
    end
  end
end
