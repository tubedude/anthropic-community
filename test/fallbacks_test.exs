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
end
