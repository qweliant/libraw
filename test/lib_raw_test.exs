defmodule LibRawTest do
  use ExUnit.Case, async: true

  describe "decode/2" do
    test "returns :io_error for a missing file" do
      assert LibRaw.decode("nonexistent.cr3") == {:error, :io_error}
    end

    test "rejects an invalid :output_bps before touching the NIF" do
      assert LibRaw.decode("nonexistent.cr3", output_bps: 99) ==
               {:error, {:invalid_output_bps, 99}}
    end

    test "rejects an invalid :gamma before touching the NIF" do
      assert LibRaw.decode("nonexistent.cr3", gamma: :bad) ==
               {:error, {:invalid_gamma, :bad}}
    end

    test "returns :invalid_path for a path containing a null byte" do
      assert LibRaw.decode("bad\0path.cr3") == {:error, :invalid_path}
    end

    test "accepts a charlist path, like File does" do
      assert LibRaw.decode(~c"nonexistent.cr3") == {:error, :io_error}
    end

    test "raises ArgumentError naming a non-boolean option" do
      assert_raise ArgumentError, ~r/:half_size to be a boolean, got: "yes"/, fn ->
        LibRaw.decode("nonexistent.cr3", half_size: "yes")
      end
    end
  end

  describe "metadata/1" do
    test "returns :io_error for a missing file" do
      assert LibRaw.metadata("nonexistent.cr3") == {:error, :io_error}
    end

    test "accepts a charlist path" do
      assert LibRaw.metadata(~c"nonexistent.cr3") == {:error, :io_error}
    end
  end

  describe "thumbnail/1" do
    test "accepts a charlist path" do
      assert LibRaw.thumbnail(~c"nonexistent.cr3") == {:error, :io_error}
    end
  end
end
