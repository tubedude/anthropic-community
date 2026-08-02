defmodule Anthropic.Messages.StreamAccumulator do
  @moduledoc """
  Folds a stream of `Anthropic.Messages.StreamEvent` structs (as produced by
  `Anthropic.Messages.stream/2`) into a final `Anthropic.Messages.Message` — the streaming
  equivalent of `Anthropic.Messages.create/2`'s return value.
  """

  alias Anthropic.Messages.{Message, Content}
  alias Anthropic.Messages.Content.Citation
  alias Anthropic.Messages.StreamEvent, as: SE

  @spec accumulate(Enumerable.t()) :: {:ok, Message.t()} | {:error, Anthropic.Error.t()}
  def accumulate(event_stream) do
    event_stream
    |> Enum.reduce_while({%Message{content: []}, %{}}, &fold/2)
    |> case do
      {:error, _reason} = error -> error
      {%Message{} = message, blocks} -> {:ok, %{message | content: finalize_blocks(blocks)}}
    end
  end

  defp fold(%SE.MessageStart{message: partial}, {_msg, _blocks}), do: {:cont, {partial, %{}}}

  defp fold(%SE.ContentBlockStart{index: index, content_block: block}, {msg, blocks}) do
    entry = %{block: block, raw_json: if(json_input_block?(block), do: "", else: nil)}
    {:cont, {msg, Map.put(blocks, index, entry)}}
  end

  defp fold(%SE.ContentBlockDelta{index: index, delta: delta}, {msg, blocks}) do
    {:cont, {msg, Map.update!(blocks, index, &apply_delta(&1, delta))}}
  end

  defp fold(%SE.ContentBlockStop{}, acc), do: {:cont, acc}

  defp fold(%SE.MessageDelta{delta: delta, usage: usage}, {msg, blocks}) do
    updated = %{
      msg
      | stop_reason: delta["stop_reason"] || msg.stop_reason,
        stop_sequence: delta["stop_sequence"] || msg.stop_sequence,
        stop_details: delta["stop_details"] || msg.stop_details,
        usage: Map.merge(msg.usage || %{}, usage || %{})
    }

    {:cont, {updated, blocks}}
  end

  defp fold(%SE.MessageStop{}, acc), do: {:cont, acc}
  defp fold(%SE.Ping{}, acc), do: {:cont, acc}
  # Unrecognized-but-well-formed events carry no content to fold — skip them (forward-compat).
  defp fold(%SE.Unknown{}, acc), do: {:cont, acc}
  defp fold(%SE.Error{error: error}, _acc), do: {:halt, {:error, error}}

  defp apply_delta(%{block: %Content.Text{text: text} = block} = entry, %{
         "type" => "text_delta",
         "text" => piece
       }) do
    %{entry | block: %{block | text: text <> piece}}
  end

  defp apply_delta(%{raw_json: raw_json} = entry, %{
         "type" => "input_json_delta",
         "partial_json" => piece
       })
       when is_binary(raw_json) do
    %{entry | raw_json: raw_json <> piece}
  end

  defp apply_delta(%{block: %Content.Thinking{thinking: thinking} = block} = entry, %{
         "type" => "thinking_delta",
         "thinking" => piece
       }) do
    %{entry | block: %{block | thinking: thinking <> piece}}
  end

  defp apply_delta(%{block: %Content.Thinking{} = block} = entry, %{
         "type" => "signature_delta",
         "signature" => signature
       }) do
    %{entry | block: %{block | signature: signature}}
  end

  # `citations_delta` appends one citation to the owning text block's `citations` list — the
  # streaming equivalent of the `citations` array `Content.from_json/1` decodes for a
  # non-streaming response. Decode it into the same typed citation struct so the streamed and
  # non-streamed Text blocks are identical.
  defp apply_delta(%{block: %Content.Text{citations: citations} = block} = entry, %{
         "type" => "citations_delta",
         "citation" => citation
       }) do
    %{entry | block: %{block | citations: (citations || []) ++ [Citation.from_json(citation)]}}
  end

  defp apply_delta(entry, _delta), do: entry

  defp finalize_blocks(blocks) do
    blocks
    |> Enum.sort_by(fn {index, _entry} -> index end)
    |> Enum.map(fn {_index, entry} -> finalize_block(entry) end)
  end

  defp finalize_block(%{block: block, raw_json: raw_json}) when is_binary(raw_json) do
    input =
      case Jason.decode(raw_json) do
        {:ok, decoded} -> decoded
        {:error, _reason} -> %{}
      end

    %{block | input: input}
  end

  defp finalize_block(%{block: block}), do: block

  # Content-block types whose `input` arrives as streamed `input_json_delta` JSON-string
  # fragments (rather than as a complete map up front) and so need the raw_json buffer
  # above — both native client tool calls and server-executed tool calls (web_search,
  # code_execution, ...) use this same delta protocol.
  defp json_input_block?(%Content.ToolUse{}), do: true
  defp json_input_block?(%Content.ServerToolUse{}), do: true
  defp json_input_block?(_block), do: false
end
