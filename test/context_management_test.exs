defmodule Anthropic.ContextManagementTest do
  use ExUnit.Case, async: true

  alias Anthropic.ContextManagement, as: CM

  test "compact/0 builds a compaction edit" do
    assert CM.compact() == %{type: "compact_20260112"}
  end

  test "clear_tool_uses/1 without options" do
    assert CM.clear_tool_uses() == %{type: "clear_tool_uses_20250919"}
  end

  test "clear_tool_uses/1 with clear_tool_inputs" do
    assert CM.clear_tool_uses(clear_tool_inputs: true) == %{
             type: "clear_tool_uses_20250919",
             clear_tool_inputs: true
           }
  end

  test "clear_thinking/0 builds a clear-thinking edit" do
    assert CM.clear_thinking() == %{type: "clear_thinking_20251015"}
  end

  test "new/1 wraps edits into a context_management param" do
    assert CM.new([CM.compact()]) == %{edits: [%{type: "compact_20260112"}]}

    assert CM.new([CM.clear_tool_uses(), CM.clear_thinking()]) == %{
             edits: [
               %{type: "clear_tool_uses_20250919"},
               %{type: "clear_thinking_20251015"}
             ]
           }
  end
end
