defmodule Plug.Upload.Supervisor do
  @moduledoc false
  use Supervisor
  require Logger

  @temp_env_vars ~w(TMPDIR TMP TEMP)s
  @dir_table Plug.Upload.Dir
  @path_table Plug.Upload.Path
  @otp_vsn System.otp_release() |> String.to_integer()
  @write_mode if @otp_vsn >= 25, do: :auto, else: true
  @ets_opts [:public, :named_table, read_concurrency: true, write_concurrency: @write_mode]

  def start_link(args) do
    Supervisor.start_link(__MODULE__, args, name: __MODULE__)
  end

  @impl true
  def init(_args) do
    # Initialize the upload system
    # PLUG_TMPDIR is explicitly configured, so we don't require the
    # permissions to be changed, as the file system may not support it
    {tmp, strict?} =
      if plug_tmp = System.get_env("PLUG_TMPDIR") do
        {Path.expand(plug_tmp), false}
      else
        {Enum.find_value(@temp_env_vars, "/tmp", &System.get_env/1) |> Path.expand(), true}
      end

    cwd = Path.join(File.cwd!(), "tmp")
    # Add a random component to avoid clashes between nodes
    suffix = :crypto.strong_rand_bytes(6) |> Base.url_encode64()

    # Only fall back to the current directory if the tmp one cannot be used
    dir =
      make_private_dir(tmp, suffix, strict?) ||
        make_private_dir(cwd, suffix, true)

    unless dir do
      Logger.warning(
        "could not create a private tmp directory to store uploads in " <>
          "#{inspect(tmp)} nor #{inspect(cwd)}, file uploads will fail. " <>
          "Set PLUG_TMPDIR to a directory with write permission"
      )
    end

    :persistent_term.put(Plug.Upload, List.wrap(dir))

    :ets.new(@dir_table, [:set | @ets_opts])
    :ets.new(@path_table, [:duplicate_bag | @ets_opts])

    children = [
      Plug.Upload.Terminator,
      {PartitionSupervisor, child_spec: Plug.Upload, name: Plug.Upload}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  # Since File.mkdir/1 fails if the directory exists, the directory
  # is guaranteed to belong to the current user, which we then
  # restrict to the current user.
  defp make_private_dir(root, suffix, strict?) do
    path = root <> "/plug-" <> suffix

    with :ok <- File.mkdir_p(root),
         :ok <- File.mkdir(path),
         chmod when chmod == :ok or not strict? <- File.chmod(path, 0o700) do
      path
    else
      _ -> nil
    end
  end
end
