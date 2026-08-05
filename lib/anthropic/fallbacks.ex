defmodule Anthropic.Fallbacks do
  @moduledoc """
  Builds the `fallbacks` request param for [server-side refusal
  fallbacks](https://platform.claude.com/docs/en/about-claude/models/introducing-claude-fable-5)
  (Claude Fable 5). On a policy decline the API re-runs the same request on a fallback model
  within the same call, rather than simply stopping. Requires the
  `server-side-fallback-2026-06-01` beta header — pass it via `:betas` at the call site.

  Each switch point is reported as an `Anthropic.Messages.Content.Fallback` block in the
  response `content`; the served-by signal is a `fallback_message` entry in
  `usage["iterations"]`. A final `stop_reason` of `"refusal"` means the whole chain refused.

  ## Examples

      Anthropic.Messages.create(client,
        model: "claude-fable-5",
        max_tokens: 16_000,
        betas: ["server-side-fallback-2026-06-01"],
        fallbacks: Anthropic.Fallbacks.build(["claude-opus-4-8"]),
        messages: [%{role: "user", content: "..."}]
      )

      # Per-entry max_tokens override
      Anthropic.Fallbacks.build([[model: "claude-opus-4-8", max_tokens: 4096]])
  """

  # The API accepts 1–3 fallback entries and requires the models be distinct.
  @max_entries 3

  @doc """
  Builds a `fallbacks` list. Each entry is either a bare model-id string or a keyword
  list / map carrying `:model` (required) and an optional `:max_tokens` override for that
  attempt.

  Raises `ArgumentError` if the list is empty, longer than #{@max_entries} entries, or names
  the same model twice — all three are rejected by the API, so failing here keeps the round
  trip out of it. (`ArgumentError` rather than `NimbleOptions.ValidationError`: this validates
  a positional argument, not an options list.)
  """
  @spec build(list(String.t() | keyword() | map())) :: list(map())
  def build(entries) when is_list(entries) do
    entries
    |> Enum.map(&entry/1)
    |> validate_entries()
  end

  defp validate_entries([]) do
    raise ArgumentError, "fallbacks requires at least one entry"
  end

  defp validate_entries(entries) when length(entries) > @max_entries do
    raise ArgumentError,
          "fallbacks accepts at most #{@max_entries} entries, got: #{length(entries)}"
  end

  defp validate_entries(entries) do
    models = Enum.map(entries, & &1.model)

    case models -- Enum.uniq(models) do
      [] ->
        entries

      [duplicate | _rest] ->
        raise ArgumentError, "duplicate fallback model: #{inspect(duplicate)}"
    end
  end

  defp entry(model) when is_binary(model), do: %{model: model}

  defp entry(opts) when is_list(opts) do
    %{model: Keyword.fetch!(opts, :model)}
    |> maybe_put(:max_tokens, opts[:max_tokens])
  end

  # Normalize at the boundary so `validate_entries/1` can rely on an atom `:model` key —
  # otherwise a JSON-shaped `%{"model" => _}` leaks a confusing KeyError out of an internal
  # helper and slips past duplicate detection.
  defp entry(%{model: _} = map), do: map

  defp entry(%{"model" => model} = map) do
    map
    |> Map.delete("model")
    |> Map.put(:model, model)
  end

  defp entry(%{} = map) do
    raise ArgumentError, "fallback entry requires a :model key, got: #{inspect(map)}"
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
