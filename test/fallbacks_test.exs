defmodule Anthropic.FallbacksTest do
  use ExUnit.Case, async: true

  alias Anthropic.Fallbacks

  test "build/1 maps bare model strings to fallback entries" do
    assert Fallbacks.build(["claude-opus-4-8"]) == [%{model: "claude-opus-4-8"}]
  end

  test "build/1 supports a per-entry max_tokens override via keyword" do
    assert Fallbacks.build([[model: "claude-opus-4-8", max_tokens: 4096]]) == [
             %{model: "claude-opus-4-8", max_tokens: 4096}
           ]
  end

  test "build/1 passes map entries through unchanged" do
    assert Fallbacks.build([%{model: "claude-opus-4-8"}]) == [%{model: "claude-opus-4-8"}]
  end

  test "build/1 raises when a keyword entry is missing :model" do
    assert_raise KeyError, fn -> Fallbacks.build([[max_tokens: 4096]]) end
  end

  test "build/1 accepts up to three entries" do
    models = ["claude-opus-4-8", "claude-sonnet-5", "claude-haiku-4-5"]
    assert length(Fallbacks.build(models)) == 3
  end

  test "build/1 rejects an empty list" do
    assert_raise ArgumentError, ~r/at least one entry/, fn -> Fallbacks.build([]) end
  end

  test "build/1 rejects more than three entries" do
    assert_raise ArgumentError, ~r/at most 3 entries/, fn ->
      Fallbacks.build(["a", "b", "c", "d"])
    end
  end

  test "build/1 normalizes a string-keyed map entry to the atom key" do
    assert Fallbacks.build([%{"model" => "claude-opus-4-8"}]) == [%{model: "claude-opus-4-8"}]
  end

  test "build/1 catches duplicates across mixed entry shapes" do
    assert_raise ArgumentError, ~r/duplicate fallback model/, fn ->
      Fallbacks.build(["claude-opus-4-8", %{"model" => "claude-opus-4-8"}])
    end
  end

  test "build/1 raises ArgumentError, not KeyError, for a map without a model" do
    assert_raise ArgumentError, ~r/requires a :model key/, fn ->
      Fallbacks.build([%{"max_tokens" => 10}])
    end
  end

  test "build/1 rejects duplicate models" do
    assert_raise ArgumentError, ~r/duplicate fallback model/, fn ->
      Fallbacks.build(["claude-opus-4-8", "claude-opus-4-8"])
    end
  end
end
