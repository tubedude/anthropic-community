defmodule Anthropic.Messages.StreamEvent.Unknown do
  @moduledoc """
  A well-formed SSE frame whose top-level `type` this library doesn't model yet (e.g. a
  `tool_change` event the API adds in a future version). Carrying it as its own struct —
  rather than a terminal `Anthropic.Messages.StreamEvent.Error` — keeps an otherwise-valid
  stream flowing: `Anthropic.Messages.StreamAccumulator` ignores it, and callers can pattern
  match on `%Unknown{type: ...}` to opt into handling a new event type without a library bump.
  """

  defstruct [:type, :data]

  @type t :: %__MODULE__{type: String.t(), data: map()}
end
