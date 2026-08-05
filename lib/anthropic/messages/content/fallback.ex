defmodule Anthropic.Messages.Content.Fallback do
  @moduledoc """
  A switch-point marker in a response `content` list, emitted when server-side refusal
  fallbacks (see `Anthropic.Fallbacks`) route a turn from one model to another: `from` and
  `to` each carry the model that declined and the model that continued (`%{"model" => ...}`).
  It's an audit marker along for the ride — `Anthropic.ToolRunner` and `Message.tool_uses/1`
  don't match on it — and the block itself round-trips through
  `Anthropic.Messages.Content.to_json/1` unchanged.

  The *turn* containing it does not round-trip verbatim, though: when a fallback happened
  mid-output, the API rejects a replayed turn that still carries the declined model's
  `thinking`, `redacted_thinking`, `tool_use`, or unpaired `server_tool_use` blocks from
  before the marker. `Anthropic.Messages.Message.to_param/1` strips those, so replaying
  history through it (as `Anthropic.ToolRunner` does) is safe; hand-built `messages` entries
  need to apply the same rule themselves.
  """

  defstruct [:from, :to]

  @type t :: %__MODULE__{from: map(), to: map()}
end
