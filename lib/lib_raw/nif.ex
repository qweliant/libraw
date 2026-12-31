defmodule LibRaw.NIF do
  @moduledoc false

  version = Mix.Project.config()[:version]

  # RustlerPrecompiled only consults `config :rustler_precompiled, :force_build,
  # libraw: true` via `Keyword.put_new/3`, so passing `:force_build` here would
  # otherwise shadow it and silently ignore the documented escape hatch — the
  # very one its own download-failure message tells users to reach for.
  force_build? =
    System.get_env("LIBRAW_BUILD") in ["1", "true"] or
      Application.compile_env(:rustler_precompiled, [:force_build, :libraw], false)

  use RustlerPrecompiled,
    otp_app: :libraw,
    crate: "libraw_nif",
    version: version,
    base_url: "https://github.com/qweliant/libraw/releases/download/v#{version}",
    nif_versions: ["2.15", "2.16", "2.17"],
    targets: ~w(
      aarch64-apple-darwin
      x86_64-apple-darwin
      x86_64-unknown-linux-gnu
      aarch64-unknown-linux-gnu
      x86_64-pc-windows-msvc
    ),
    # For source builds only.
    features: if(System.get_env("LIBRAW_SRC"), do: ["bundled"], else: []),
    force_build: force_build?

  # Errors are an atom for every known libraw code, or {:libraw_error, code}.
  @type nif_error :: atom() | {:libraw_error, integer()}

  # Called on dirty CPU scheduler — a full decode takes hundreds of ms to seconds.
  @spec decode_nif(String.t(), integer(), integer(), integer(), float(), float(), integer()) ::
          {:ok,
           %{
             pixels: binary(),
             width: non_neg_integer(),
             height: non_neg_integer(),
             colors: non_neg_integer(),
             bps: non_neg_integer()
           }}
          | {:error, nif_error()}
  def decode_nif(
        _path,
        _use_camera_wb,
        _no_auto_bright,
        _output_bps,
        _gamma0,
        _gamma1,
        _half_size
      ),
      do: :erlang.nif_error(:nif_not_loaded)

  # Called on dirty CPU scheduler — opening+reading EXIF is cheap but can block on I/O.
  @spec metadata_nif(String.t()) ::
          {:ok,
           %{
             camera_make: String.t(),
             camera_model: String.t(),
             captured_at: :calendar.datetime() | nil,
             iso: float(),
             shutter: float(),
             aperture: float(),
             orientation: integer()
           }}
          | {:error, nif_error()}
  def metadata_nif(_path),
    do: :erlang.nif_error(:nif_not_loaded)

  # Called on dirty CPU scheduler — reads the embedded preview from disk.
  @spec thumbnail_nif(String.t()) ::
          {:ok,
           %{
             format: :jpeg | :bitmap,
             data: binary(),
             width: non_neg_integer() | nil,
             height: non_neg_integer() | nil,
             colors: non_neg_integer() | nil,
             bps: non_neg_integer() | nil
           }}
          | {:error, nif_error()}
  def thumbnail_nif(_path),
    do: :erlang.nif_error(:nif_not_loaded)
end
