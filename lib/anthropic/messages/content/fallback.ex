defmodule Anthropic.Messages.Content.Fallback do
  @moduledoc """
  A switch-point marker in a response `content` list, emitted when server-side refusal
  fallbacks (see `Anthropic.Fallbacks`) route a turn from one model to another: `from` and
  `to` each carry the model that declined and the model that continued (`%{"model" => ...}`).
  It's an audit marker along for the ride — `Anthropic.ToolRunner` and `Message.tool_uses/1`
  don't match on it — and round-trips through `Anthropic.Messages.Content.to_json/1` unchanged.
  """

  defstruct [:from, :to]

  @type t :: %__MODULE__{from: map(), to: map()}
end
