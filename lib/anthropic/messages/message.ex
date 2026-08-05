defmodule Anthropic.Messages.Message do
  @moduledoc """
  A message returned by the Anthropic Messages API — the `{:ok, message}` result of
  `Anthropic.Messages.create/2` or the final fold of `Anthropic.Messages.stream/2`.
  """

  alias Anthropic.Messages.Content

  alias Anthropic.Messages.Content.{
    ToolUse,
    ServerToolUse,
    Thinking,
    RedactedThinking,
    Fallback,
    WebSearchToolResult,
    WebFetchToolResult,
    CodeExecutionToolResult,
    BashCodeExecutionToolResult,
    TextEditorCodeExecutionToolResult
  }

  defstruct [
    :id,
    :type,
    :role,
    :model,
    :stop_reason,
    :stop_sequence,
    :stop_details,
    content: [],
    usage: %{}
  ]

  @type t :: %__MODULE__{
          id: String.t() | nil,
          type: String.t() | nil,
          role: String.t() | nil,
          content: list(Content.t()),
          model: String.t() | nil,
          stop_reason: String.t() | nil,
          stop_sequence: String.t() | nil,
          stop_details: map() | nil,
          usage: map()
        }

  @spec from_json(map()) :: t()
  def from_json(body) when is_map(body) do
    %__MODULE__{
      id: body["id"],
      type: body["type"],
      role: body["role"],
      content: Enum.map(body["content"] || [], &Content.from_json/1),
      model: body["model"],
      stop_reason: body["stop_reason"],
      stop_sequence: body["stop_sequence"],
      stop_details: body["stop_details"],
      usage: body["usage"] || %{}
    }
  end

  @doc """
  Converts this message into a plain map suitable for the `messages` request param, for
  continuing a conversation (tool-use loop, multi-turn chat).

  If the message contains a `fallback` block (server-side refusal fallbacks — see
  `Anthropic.Fallbacks`), the model-internal blocks that precede the final marker are
  dropped, since the API rejects a replayed turn that carries the declined model's
  reasoning. Messages without a fallback block — effectively all of them — pass through
  untouched.
  """
  @spec to_param(t()) :: map()
  def to_param(%__MODULE__{role: role, content: content}) do
    %{role: role, content: content |> echo_safe_content() |> Enum.map(&Content.to_json/1)}
  end

  # After a mid-output fallback the turn contains work from two models. The API requires that
  # `thinking`, `redacted_thinking`, `tool_use`, and any unpaired `server_tool_use` block
  # *before* the final `fallback` marker be omitted when the turn is echoed back — they
  # belong to the model that declined, not the one that continued. Text blocks, paired
  # server-tool blocks, and everything after the boundary replay normally; the marker itself
  # is an ignored audit block, so it's kept.
  defp echo_safe_content(content) do
    case last_fallback_index(content) do
      nil ->
        content

      index ->
        {before_marker, from_marker} = Enum.split(content, index)
        # Scoped to the pre-marker slice: a result block after the boundary belongs to the
        # continuation model, so it can't be what pairs a declined `server_tool_use`.
        paired = paired_tool_use_ids(before_marker)

        Enum.filter(before_marker, &echoable_before_fallback?(&1, paired)) ++ from_marker
    end
  end

  defp last_fallback_index(content) do
    content
    |> Enum.with_index()
    |> Enum.reduce(nil, fn
      {%Fallback{}, index}, _last -> index
      _other, last -> last
    end)
  end

  defp echoable_before_fallback?(%Thinking{}, _paired), do: false
  defp echoable_before_fallback?(%RedactedThinking{}, _paired), do: false
  defp echoable_before_fallback?(%ToolUse{}, _paired), do: false

  defp echoable_before_fallback?(%ServerToolUse{id: id}, paired),
    do: MapSet.member?(paired, id)

  defp echoable_before_fallback?(_block, _paired), do: true

  # `server_tool_use` blocks replay only alongside their matching result block.
  defp paired_tool_use_ids(content) do
    content
    |> Enum.map(&result_tool_use_id/1)
    |> Enum.reject(&is_nil/1)
    |> MapSet.new()
  end

  defp result_tool_use_id(%WebSearchToolResult{tool_use_id: id}), do: id
  defp result_tool_use_id(%WebFetchToolResult{tool_use_id: id}), do: id
  defp result_tool_use_id(%CodeExecutionToolResult{tool_use_id: id}), do: id
  defp result_tool_use_id(%BashCodeExecutionToolResult{tool_use_id: id}), do: id
  defp result_tool_use_id(%TextEditorCodeExecutionToolResult{tool_use_id: id}), do: id
  defp result_tool_use_id(_block), do: nil

  @doc """
  True if this message is asking the caller to run tools.

  `Anthropic.ToolRunner` matches `stop_reason: "tool_use"` in a function head for the same
  condition rather than calling this, so the two must be changed together.
  """
  @spec tool_use?(t()) :: boolean()
  def tool_use?(%__MODULE__{stop_reason: "tool_use"}), do: true
  def tool_use?(%__MODULE__{}), do: false

  @doc """
  All `tool_use` content blocks the assistant is asking the caller to run, in order.

  Filtered through the same replay rules as `to_param/1`: a `tool_use` belonging to a model
  that declined before a mid-output `fallback` marker is excluded, because the API voids it
  at the boundary and strips it from the replayed turn. Executing one would fire real side
  effects for a call the API discarded, and would leave its `tool_result` unmatched in the
  next request. Read `message.content` directly to inspect the declined attempt.
  """
  @spec tool_uses(t()) :: list(ToolUse.t())
  def tool_uses(%__MODULE__{content: content}) do
    content
    |> echo_safe_content()
    |> Enum.filter(&match?(%ToolUse{}, &1))
  end
end
