defmodule LibRaw do
  @moduledoc """
  Native camera RAW decoding for the BEAM via a Rustler NIF wrapping libraw.

  ## Prerequisites

  libraw must be installed on every machine that runs this library, including
  machines using the precompiled NIF — it is linked dynamically at runtime:

      # macOS
      brew install libraw

      # Debian / Ubuntu
      apt install libraw-dev

  A Rust toolchain is **not** required on supported targets (macOS and Linux
  on x86_64 and ARM64), where a precompiled NIF is downloaded instead.

  The precompiled NIFs link a specific ABI of libraw's thread-safe build —
  `libraw_r.so.23` on Linux (libraw 0.21.x, Ubuntu 24.04+) and
  `libraw_r.25.dylib` on macOS (libraw 0.22.x, current Homebrew). It ships in
  the same package as plain libraw. If your system provides a different major
  version, set `LIBRAW_BUILD=1` to build from source against whatever you
  have. See the [README](readme.html) for the full platform table.

  Requires Elixir 1.15 or later.

  ## Examples

      {:ok, image} = LibRaw.decode("/path/to/photo.CR3")
      # => %{pixels: <<...>>, width: 6000, height: 4000, colors: 3, bps: 8}

      {:ok, meta} = LibRaw.metadata("/path/to/photo.CR3")
      # => %{camera_make: "Canon", camera_model: "EOS R5",
      #      captured_at: ~N[2023-06-15 10:32:11], ...}

      {:ok, preview} = LibRaw.thumbnail("/path/to/photo.CR3")
      # => %{format: :jpeg, data: <<0xFF, 0xD8, ...>>, width: 6000, height: 4000, ...}

  ## Errors

  Problems with the file or with libraw return `{:error, reason}`; see
  `t:error_reason/0`. Passing an argument of the wrong type, such as a
  non-boolean `:half_size`, raises `ArgumentError`.
  """

  alias LibRaw.NIF

  @type decode_opts :: [
          use_camera_wb: boolean(),
          no_auto_bright: boolean(),
          output_bps: 8 | 16,
          gamma: :srgb | :linear | {number(), number()},
          half_size: boolean()
        ]

  @type image :: %{
          pixels: binary(),
          width: non_neg_integer(),
          height: non_neg_integer(),
          colors: non_neg_integer(),
          bps: non_neg_integer()
        }

  @type metadata :: %{
          camera_make: String.t(),
          camera_model: String.t(),
          captured_at: NaiveDateTime.t() | nil,
          iso: float(),
          shutter: float(),
          aperture: float(),
          orientation: integer()
        }

  @type thumbnail :: %{
          format: :jpeg | :bitmap,
          data: binary(),
          width: non_neg_integer() | nil,
          height: non_neg_integer() | nil,
          colors: non_neg_integer() | nil,
          bps: non_neg_integer() | nil
        }

  @typedoc """
  Why a call failed.

    * `:io_error` — file missing, unreadable, or too short to identify.
    * `:unsupported_format` — not a RAW file, or a camera this libraw version
      doesn't recognise. On a file you know is valid, upgrade libraw.
    * `:data_error` — the RAW file is truncated or corrupt.
    * `:no_thumbnail` — `thumbnail/1` only: the file has no embedded preview.
    * `:unsupported_thumbnail` — `thumbnail/1` only: the preview is in a
      format libraw cannot extract.
    * `:out_of_memory`, `:too_big`, `:mempool_overflow` — the image exceeds
      available memory or libraw's limits.
    * `:invalid_path` — the path contains a null byte.
    * `{:invalid_output_bps, value}`, `{:invalid_gamma, value}` — a bad
      `decode/2` option, rejected before the NIF runs.
    * `{:libraw_error, code}` — any libraw code without a mapping here, e.g.
      one introduced by a newer libraw.

  The remaining atoms (`:unspecified_error`, `:nonexistent_image`,
  `:out_of_order_call`, `:input_closed`, `:not_implemented`, `:cancelled`,
  `:bad_crop`) mirror libraw's own error codes and are not expected from the
  calls this library makes.
  """
  @type error_reason ::
          :io_error
          | :unsupported_format
          | :data_error
          | :no_thumbnail
          | :unsupported_thumbnail
          | :out_of_memory
          | :too_big
          | :mempool_overflow
          | :invalid_path
          | :unspecified_error
          | :nonexistent_image
          | :out_of_order_call
          | :input_closed
          | :not_implemented
          | :cancelled
          | :bad_crop
          | {:invalid_output_bps, term()}
          | {:invalid_gamma, term()}
          | {:libraw_error, integer()}

  # sRGB gamma curve parameters used by dcraw (-g 2.4 12.92)
  @gamma_srgb {2.4, 12.92}
  # Linear (no gamma correction)
  @gamma_linear {1.0, 1.0}

  @doc """
  Decode a RAW image file, returning processed pixel data.

  Runs the full libraw pipeline: open → unpack → dcraw_process →
  in-memory bitmap. The NIF call is dispatched to a Dirty CPU scheduler
  because a full decode takes hundreds of milliseconds to several seconds,
  depending on sensor size and CPU.

  If you only need something to look at, `thumbnail/1` is usually much
  faster. If you need real pixels but not full resolution, pass
  `half_size: true`.

  ## Parameters

    * `path` — `Path.t()`. Filesystem path to a camera RAW file. Passed
      to libraw verbatim; non-ASCII paths work because the NIF takes a
      UTF-8 binary, not a charlist.
    * `opts` — keyword list. See *Options* below.

  ## Options

    * `:use_camera_wb` — use the white balance stored in the file
      (default: `true`).
    * `:no_auto_bright` — disable libraw's automatic brightening
      (default: `false`).
    * `:output_bps` — bits per sample, either `8` or `16`
      (default: `8`). Other values return `{:error, {:invalid_output_bps, n}}`
      without touching the NIF.
    * `:gamma` — gamma curve: `:srgb`, `:linear`, or a `{g0, g1}` tuple
      of numbers (default: `:srgb`). Anything else returns
      `{:error, {:invalid_gamma, term}}`.
    * `:half_size` — output at half width and half height (default:
      `false`). libraw merges each 2×2 sensor block into one pixel instead
      of demosaicing, which is considerably faster and is a good fit for
      previews, scoring, or embeddings.

  ## Returns

    * `{:ok, image}` — `image` is a map with the keys:
      * `:pixels` — pixel bytes as a binary, row-major, interleaved RGB.
        With `output_bps: 16`, each sample is two bytes in native byte
        order.
      * `:width` / `:height` — pixel dimensions.
      * `:colors` — channel count (typically `3` for RGB).
      * `:bps` — bits per sample, matches `:output_bps`.
    * `{:error, reason}` — see `t:error_reason/0`.
  """
  @spec decode(Path.t(), decode_opts()) :: {:ok, image()} | {:error, error_reason()}
  def decode(path, opts \\ []) do
    path = IO.chardata_to_string(path)
    use_camera_wb = bool_opt(opts, :use_camera_wb, true)
    no_auto_bright = bool_opt(opts, :no_auto_bright, false)
    half_size = bool_opt(opts, :half_size, false)
    output_bps = Keyword.get(opts, :output_bps, 8)
    gamma_opt = Keyword.get(opts, :gamma, :srgb)

    with :ok <- validate_bps(output_bps),
         {:ok, {g0, g1}} <- resolve_gamma(gamma_opt) do
      NIF.decode_nif(path, use_camera_wb, no_auto_bright, output_bps, g0, g1, half_size)
    end
  end

  @doc """
  Read EXIF metadata from a RAW image file without running the full
  decode pipeline.

  Only `libraw_open_file` is called, so this is dramatically cheaper
  than `decode/2`. Still scheduled on a Dirty CPU scheduler because the
  open touches disk.

  ## Parameters

    * `path` — `Path.t()`. Filesystem path to a camera RAW file.

  ## Returns

    * `{:ok, metadata}` — `metadata` is a map with the keys:
      * `:camera_make` — manufacturer name (e.g. `"Canon"`).
      * `:camera_model` — model name (e.g. `"EOS R5"`).
      * `:captured_at` — `NaiveDateTime` read from the camera's clock, or
        `nil` if the file has no timestamp. Cameras record local time with
        no timezone, so this is deliberately not a `DateTime`: attaching a
        zone is up to you. See *Capture time* below.
      * `:iso` — ISO speed as a float.
      * `:shutter` — shutter speed in seconds as a float (e.g. `0.004`
        for 1/250s).
      * `:aperture` — f-number as a float.
      * `:orientation` — libraw's `flip` code, not an EXIF orientation
        tag: `0` none, `3` 180°, `5` 90° counter-clockwise, `6` 90°
        clockwise.
    * `{:error, reason}` — see `t:error_reason/0`.

  ## Capture time

  libraw converts the camera's timestamp using the host machine's timezone.
  This library undoes that conversion so the result is the same on every
  machine. One edge case remains: on a host whose timezone observes daylight
  saving time, a photo taken inside the skipped "spring forward" hour comes
  back one hour later. Hosts running in UTC are exact.
  """
  @spec metadata(Path.t()) :: {:ok, metadata()} | {:error, error_reason()}
  def metadata(path) do
    case NIF.metadata_nif(IO.chardata_to_string(path)) do
      {:ok, raw} ->
        {:ok, Map.update!(raw, :captured_at, &to_naive/1)}

      error ->
        error
    end
  end

  @doc """
  Extract the preview image embedded in a RAW file, without decoding the
  RAW data.

  Nearly every camera writes a JPEG preview into the RAW file, often at or
  near full resolution. Reading it is typically far faster than `decode/2`,
  which makes it the right tool for thumbnails, galleries, and culling.

  The preview is whatever the camera rendered: it reflects in-camera
  settings (picture style, white balance), not the options `decode/2`
  takes. It is **not** rotated; apply `:orientation` from `metadata/1`
  yourself.

  ## Parameters

    * `path` — `Path.t()`. Filesystem path to a camera RAW file.

  ## Returns

    * `{:ok, thumbnail}` — `thumbnail` is a map with the keys:
      * `:format` — `:jpeg` (most cameras) or `:bitmap`.
      * `:data` — for `:jpeg`, a complete JPEG file you can write to disk or
        hand to an image library as-is. For `:bitmap`, raw interleaved
        pixels in the same layout as `decode/2`.
      * `:width` / `:height` — preview dimensions, or `nil` if the file
        doesn't record them.
      * `:colors` / `:bps` — channel count and bits per sample for
        `:bitmap`; `nil` for `:jpeg`, where they are only known after
        decoding the JPEG.
    * `{:error, :no_thumbnail}` — the file has no embedded preview.
    * `{:error, reason}` — see `t:error_reason/0`.
  """
  @spec thumbnail(Path.t()) :: {:ok, thumbnail()} | {:error, error_reason()}
  def thumbnail(path), do: NIF.thumbnail_nif(IO.chardata_to_string(path))

  # --- private helpers ---

  defp validate_bps(bps) when bps in [8, 16], do: :ok
  defp validate_bps(bps), do: {:error, {:invalid_output_bps, bps}}

  defp resolve_gamma(:srgb), do: {:ok, @gamma_srgb}
  defp resolve_gamma(:linear), do: {:ok, @gamma_linear}

  defp resolve_gamma({g0, g1}) when is_number(g0) and is_number(g1),
    do: {:ok, {g0 * 1.0, g1 * 1.0}}

  defp resolve_gamma(other), do: {:error, {:invalid_gamma, other}}

  # The NIF takes plain integers, so booleans cross the boundary as 1/0.
  defp bool_opt(opts, key, default) do
    case Keyword.get(opts, key, default) do
      true ->
        1

      false ->
        0

      other ->
        raise ArgumentError, "expected #{inspect(key)} to be a boolean, got: #{inspect(other)}"
    end
  end

  # The NIF returns the camera's wall-clock time as an Erlang datetime tuple,
  # or nil when libraw found no timestamp.
  defp to_naive(nil), do: nil

  defp to_naive({{_, _, _}, {_, _, _}} = erl) do
    case NaiveDateTime.from_erl(erl) do
      {:ok, naive} -> naive
      {:error, _} -> nil
    end
  end
end
