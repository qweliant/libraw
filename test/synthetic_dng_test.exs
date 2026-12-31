defmodule LibRaw.SyntheticDNGTest do
  @moduledoc """
  Real libraw decodes against DNGs generated at test time
  (`LibRaw.Test.SyntheticDNG`), so these run on every `mix test` without a
  RAW fixture. They pin the shape of every return value; `test.smoke` still
  covers a real camera file.
  """

  use ExUnit.Case, async: true

  alias LibRaw.Test.SyntheticDNG

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    paths = %{
      dng: Path.join(dir, "full.dng"),
      no_thumb: Path.join(dir, "no_thumb.dng"),
      no_time: Path.join(dir, "no_time.dng"),
      not_raw: Path.join(dir, "not_raw.cr2")
    }

    SyntheticDNG.write!(paths.dng)
    SyntheticDNG.write!(paths.no_thumb, thumbnail: false)
    SyntheticDNG.write!(paths.no_time, timestamp: nil)
    # Large enough for libraw to read a header and reject it, rather than
    # failing early with :io_error.
    File.write!(paths.not_raw, :binary.copy(<<0x5A>>, 4096))

    {:ok, paths}
  end

  describe "decode/2" do
    test "returns 8-bit interleaved RGB at sensor size", %{dng: dng} do
      assert {:ok, img} = LibRaw.decode(dng)
      assert %{width: 64, height: 48, colors: 3, bps: 8} = img
      assert byte_size(img.pixels) == 64 * 48 * 3
    end

    test "16-bit output is two bytes per sample", %{dng: dng} do
      assert {:ok, img} = LibRaw.decode(dng, output_bps: 16)
      assert %{width: 64, height: 48, colors: 3, bps: 16} = img
      assert byte_size(img.pixels) == 64 * 48 * 3 * 2
    end

    test "half_size halves both dimensions", %{dng: dng} do
      assert {:ok, img} = LibRaw.decode(dng, half_size: true)
      assert %{width: 32, height: 24, colors: 3} = img
      assert byte_size(img.pixels) == 32 * 24 * 3
    end

    test "concurrent decodes on dirty schedulers match a sequential decode", %{dng: dng} do
      # Several LibRaw objects working in parallel is only safe with
      # libraw_r; see build.rs.
      {:ok, expected} = LibRaw.decode(dng)

      results =
        1..(System.schedulers_online() * 4)
        |> Task.async_stream(fn _ -> LibRaw.decode(dng) end,
          max_concurrency: System.schedulers_online() * 2,
          timeout: 60_000
        )
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.all?(results, &(&1 == {:ok, expected}))
    end

    test "the number of demosaicing threads doesn't change the pixels", %{tmp_dir: dir} do
      # Large enough for several tiles. In the bundled build (bundled.cpp) one
      # decode gets every core, and simultaneous ones share them.
      path = Path.join(dir, "tiles.dng")
      SyntheticDNG.write!(path, width: 1200, height: 800)
      {:ok, alone} = LibRaw.decode(path)

      1..4
      |> Task.async_stream(fn _ -> LibRaw.decode(path) end, max_concurrency: 4, timeout: 60_000)
      |> Enum.each(fn {:ok, {:ok, img}} -> assert img.pixels == alone.pixels end)
    end

    test "a non-RAW file is :unsupported_format", %{not_raw: path} do
      assert LibRaw.decode(path) == {:error, :unsupported_format}
    end
  end

  describe "metadata/1" do
    test "reads make, model and orientation", %{dng: dng} do
      assert {:ok, meta} = LibRaw.metadata(dng)
      assert meta.camera_make == "Canon"
      assert meta.camera_model == "EOS R5"
      assert meta.orientation == 0
    end

    test "captured_at is the camera's clock time, independent of host TZ", %{dng: dng} do
      # The file says 2023:06:15 10:32:11 with no zone. Before 0.3.2 this
      # came back shifted by the host's UTC offset; CI runs one job with a
      # non-UTC TZ so a regression fails there.
      assert {:ok, %{captured_at: ~N[2023-06-15 10:32:11]}} = LibRaw.metadata(dng)
    end

    test "a charlist path reads the same file", %{dng: dng} do
      assert LibRaw.metadata(String.to_charlist(dng)) == LibRaw.metadata(dng)
    end

    test "captured_at is nil when the file has no timestamp", %{no_time: path} do
      assert {:ok, %{captured_at: nil}} = LibRaw.metadata(path)
    end
  end

  describe "thumbnail/1" do
    test "returns the embedded JPEG with its dimensions", %{dng: dng} do
      assert {:ok, thumb} = LibRaw.thumbnail(dng)
      assert thumb.format == :jpeg
      assert thumb.width == SyntheticDNG.thumb_width()
      assert thumb.height == SyntheticDNG.thumb_height()
      assert thumb.colors == nil
      assert thumb.bps == nil
      # A complete JPEG: SOI marker first, EOI marker last.
      assert <<0xFF, 0xD8, _::binary>> = thumb.data
      assert binary_part(thumb.data, byte_size(thumb.data), -2) == <<0xFF, 0xD9>>
    end

    test "is :no_thumbnail when the file has no preview", %{no_thumb: path} do
      assert LibRaw.thumbnail(path) == {:error, :no_thumbnail}
    end

    test "a missing file is :io_error" do
      assert LibRaw.thumbnail("nonexistent.cr3") == {:error, :io_error}
    end
  end
end
