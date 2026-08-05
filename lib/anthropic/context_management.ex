defmodule Anthropic.ContextManagement do
  @moduledoc """
  Builds `context_management` request-param maps for long-running conversations. Two
  independent server-side strategies live here, each a distinct edit type you compose into
  an `%{edits: [...]}` map via `new/1`:

    * **Compaction** (`compact/0`) — summarizes earlier context into a `compaction` block
      when the conversation approaches the context window. Requires the
      `compact-2026-01-12` beta header. When you use it, append the full response `content`
      (not just the text) back into `messages` each turn so the compaction block is
      preserved — the API replaces the compacted history with it on the next request.
    * **Context editing** (`clear_tool_uses/1`, `clear_thinking/0`) — *clears* (not
      summarizes) stale tool results / thinking blocks. Requires the
      `context-management-2025-06-27` beta header.

  Do not mix the two beta headers: compaction uses `compact-2026-01-12`, context editing
  uses `context-management-2025-06-27`. Pass the header(s) matching the edits you build via
  the `:betas` option at the call site.

  ## Examples

      # Compaction
      Anthropic.Messages.create(client,
        model: "claude-opus-4-8",
        max_tokens: 16_000,
        betas: ["compact-2026-01-12"],
        context_management: Anthropic.ContextManagement.new([Anthropic.ContextManagement.compact()]),
        messages: messages
      )

      # Context editing — clear old tool results, including their inputs
      Anthropic.ContextManagement.new([
        Anthropic.ContextManagement.clear_tool_uses(clear_tool_inputs: true)
      ])
  """

  @doc """
  Wraps zero or more edit maps into a `context_management` param.

  An empty list is allowed and produces `%{edits: []}` — a no-op the API accepts, which is
  useful when edits are assembled conditionally. (Contrast `Anthropic.Fallbacks.build/1`,
  which rejects an empty list: the API rejects an empty `fallbacks` array, so there's nothing
  to be gained by sending one.)
  """
  @spec new(list(map())) :: map()
  def new(edits) when is_list(edits), do: %{edits: edits}

  @doc "A compaction edit (`compact_20260112`). Requires the `compact-2026-01-12` beta header."
  @spec compact() :: map()
  def compact, do: %{type: "compact_20260112"}

  @doc """
  A clear-tool-uses edit (`clear_tool_uses_20250919`) — removes old tool results. Pass
  `clear_tool_inputs: true` to also clear the originating `tool_use` params. Requires the
  `context-management-2025-06-27` beta header.
  """
  @spec clear_tool_uses(keyword()) :: map()
  def clear_tool_uses(opts \\ []) do
    %{type: "clear_tool_uses_20250919"}
    |> maybe_put(:clear_tool_inputs, opts[:clear_tool_inputs])
  end

  @doc "A clear-thinking edit (`clear_thinking_20251015`). Requires the `context-management-2025-06-27` beta header."
  @spec clear_thinking() :: map()
  def clear_thinking, do: %{type: "clear_thinking_20251015"}

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
