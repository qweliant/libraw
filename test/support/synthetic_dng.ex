defmodule LibRaw.Test.SyntheticDNG do
  @moduledoc false
  # Builds small, valid DNG files in memory so the default test suite can
  # exercise real libraw decodes without a checked-in RAW fixture.
  #
  # Layout (little-endian TIFF):
  #
  #   IFD0  raw CFA image: RGGB, 16-bit, uncompressed, with Make/Model,
  #         DateTime, DNG version and a colour matrix
  #   EXIF  DateTimeOriginal (omitted with `timestamp: nil`)
  #   IFD1  baseline JPEG preview via JPEGInterchangeFormat (513/514)
  #         (omitted with `thumbnail: false`)
  #
  # libraw ignores images smaller than 22px on either side, so keep
  # width/height above that.

  @byte 1
  @ascii 2
  @short 3
  @long 4
  @srational 10

  # 48x32 baseline JPEG, solid rgb(200, 80, 40).
  @jpeg Base.decode64!(
          "/9j/4AAQSkZJRgABAQAAAAAAAAD/2wBDAAUDBAQEAwUEBAQFBQUGBwwIBwcHBw8LCwkMEQ8SEhEPERET" <>
            "FhwXExQaFRERGCEYGh0dHx8fExciJCIeJBweHx7/2wBDAQUFBQcGBw4ICA4eFBEUHh4eHh4eHh4eHh4e" <>
            "Hh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh7/wAARCAAgADADASIAAhEBAxEB/8QA" <>
            "FQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAA" <>
            "AAAAAAf/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCIAn6ygAAAAAAAAAP/2Q=="
        )

  @thumb_width 48
  @thumb_height 32

  def thumb_width, do: @thumb_width
  def thumb_height, do: @thumb_height

  @doc """
  Write a DNG to `path`.

  Options:

    * `:width`, `:height` — sensor dimensions (default `64` x `48`).
    * `:timestamp` — EXIF `"YYYY:MM:DD HH:MM:SS"` string, or `nil` to omit
      (default `"2023:06:15 10:32:11"`).
    * `:thumbnail` — embed a JPEG preview (default `true`).
  """
  def write!(path, opts \\ []), do: File.write!(path, build(opts))

  def build(opts \\ []) do
    width = Keyword.get(opts, :width, 64)
    height = Keyword.get(opts, :height, 48)
    stamp = Keyword.get(opts, :timestamp, "2023:06:15 10:32:11")
    thumb = if Keyword.get(opts, :thumbnail, true), do: @jpeg

    pixels =
      for y <- 0..(height - 1), x <- 0..(width - 1), into: <<>> do
        <<500 + div(x * 3000, width) + div(y * 1000, height)::little-16>>
      end

    # Entry sizes never depend on offset values, so the layout settles after
    # two passes; a third costs nothing and removes any doubt.
    offsets = %{exif: 0, ifd1: 0, jpeg: 0, strip: 0}

    {parts, _} =
      Enum.reduce(1..3, {nil, offsets}, fn _, {_, off} ->
        ifd0 =
          encode_ifd(
            ifd0_entries(width, height, byte_size(pixels), stamp, off),
            next(thumb, off),
            8
          )

        exif_off = 8 + byte_size(ifd0)

        exif =
          if stamp, do: encode_ifd([{36867, @ascii, ascii(stamp)}], 0, exif_off), else: <<>>

        ifd1_off = exif_off + byte_size(exif)
        ifd1 = if thumb, do: encode_ifd(ifd1_entries(off.jpeg), 0, ifd1_off), else: <<>>
        jpeg_off = ifd1_off + byte_size(ifd1)
        strip_off = jpeg_off + byte_size(thumb || <<>>)

        {[ifd0, exif, ifd1, thumb || <<>>, pixels],
         %{exif: exif_off, ifd1: ifd1_off, jpeg: jpeg_off, strip: strip_off}}
      end)

    IO.iodata_to_binary(["II", <<42::little-16, 8::little-32>> | parts])
  end

  defp next(nil, _off), do: 0
  defp next(_thumb, off), do: off.ifd1

  defp ifd0_entries(width, height, strip_bytes, stamp, off) do
    base = [
      {254, @long, long(0)},
      {256, @long, long(width)},
      {257, @long, long(height)},
      {258, @short, short(16)},
      {259, @short, short(1)},
      # CFA
      {262, @short, short(32803)},
      {271, @ascii, ascii("Canon")},
      {272, @ascii, ascii("EOS R5")},
      {273, @long, long(off.strip)},
      {274, @short, short(1)},
      {277, @short, short(1)},
      {278, @long, long(height)},
      {279, @long, long(strip_bytes)},
      # CFARepeatPatternDim 2x2, CFAPattern RGGB
      {33421, @short, short(2) <> short(2)},
      {33422, @byte, <<0, 1, 1, 2>>},
      # DNGVersion 1.4, UniqueCameraModel, WhiteLevel
      {50706, @byte, <<1, 4, 0, 0>>},
      {50708, @ascii, ascii("Canon EOS R5")},
      {50717, @short, short(16383)},
      {50721, @srational, srationals([0.9, -0.3, -0.1, -0.4, 1.2, 0.2, -0.1, 0.2, 0.6])},
      # CalibrationIlluminant1 = D65
      {50778, @short, short(21)}
    ]

    if stamp do
      [{306, @ascii, ascii(stamp)}, {34665, @long, long(off.exif)} | base]
    else
      base
    end
  end

  defp ifd1_entries(jpeg_off) do
    [
      {254, @long, long(1)},
      {256, @long, long(@thumb_width)},
      {257, @long, long(@thumb_height)},
      # old-style JPEG
      {259, @short, short(6)},
      {513, @long, long(jpeg_off)},
      {514, @long, long(byte_size(@jpeg))}
    ]
  end

  # One TIFF IFD starting at absolute offset `start`. Values over 4 bytes are
  # stored right after the directory, word-aligned.
  defp encode_ifd(entries, next_ifd, start) do
    entries = Enum.sort_by(entries, &elem(&1, 0))
    data_start = start + 2 + 12 * length(entries) + 4

    {dir, blobs} =
      Enum.reduce(entries, {<<>>, <<>>}, fn {tag, type, value}, {dir, blobs} ->
        head = <<tag::little-16, type::little-16, count(type, value)::little-32>>

        if byte_size(value) <= 4 do
          {dir <> head <> pad(value, 4), blobs}
        else
          offset = data_start + byte_size(blobs)

          {dir <> head <> long(offset),
           blobs <> pad(value, byte_size(value) + rem(byte_size(value), 2))}
        end
      end)

    <<length(entries)::little-16>> <> dir <> long(next_ifd) <> blobs
  end

  defp count(@short, v), do: div(byte_size(v), 2)
  defp count(@long, v), do: div(byte_size(v), 4)
  defp count(@srational, v), do: div(byte_size(v), 8)
  defp count(_byte_or_ascii, v), do: byte_size(v)

  defp pad(v, size), do: v <> :binary.copy(<<0>>, size - byte_size(v))

  defp short(v), do: <<v::little-16>>
  defp long(v), do: <<v::little-32>>
  defp ascii(s), do: s <> <<0>>

  defp srationals(values) do
    for v <- values,
        into: <<>>,
        do: <<round(v * 10_000)::little-signed-32, 10_000::little-signed-32>>
  end
end
