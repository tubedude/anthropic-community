defmodule Anthropic.OutputConfig do
  @moduledoc """
  Builds `output_config` request-param maps. Two things live under `output_config`:

    * [structured outputs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)
      via `json_schema/2`, which constrains Claude's response to a given JSON Schema, and
    * [task budgets](https://platform.claude.com/docs/en/build-with-claude/effort) via the
      `:task_budget` option — a token ceiling for an agentic loop that Claude paces itself
      against (distinct from `max_tokens`, which is an enforced per-response cap Claude
      isn't aware of).

  Pass the result as the `:output_config` option to `Anthropic.Messages.create/2` or
  `stream/2`. Use `new/1` when you want `effort`/`task_budget` without constraining the
  response format; use `json_schema/2` when you also want a structured-output schema.

  ## Examples

      # Structured output only
      Anthropic.OutputConfig.json_schema(%{
        "type" => "object",
        "properties" => %{"answer" => %{"type" => "string"}},
        "required" => ["answer"]
      })

      # Effort + a 64k-token task budget (beta — pass the header at the call site)
      Anthropic.Messages.create(client,
        model: "claude-opus-4-8",
        max_tokens: 128_000,
        betas: ["task-budgets-2026-03-13"],
        output_config: Anthropic.OutputConfig.new(effort: "high", task_budget: [total: 64_000]),
        messages: [%{role: "user", content: "..."}]
      )
  """

  @schema NimbleOptions.new!(
            effort: [
              type: {:in, ["low", "medium", "high", "xhigh", "max"]},
              doc: "Reasoning effort level to apply while producing the output."
            ],
            task_budget: [
              type: {:custom, __MODULE__, :__validate_task_budget__, []},
              doc:
                "Token budget for an agentic loop (min 20,000). `total` is required; `remaining` defaults to `total` server-side — only pass it when you compact/rewrite history between requests. Requires the `task-budgets-2026-03-13` beta header."
            ]
          )

  # The API's documented floor for a task budget's `total`.
  @task_budget_min 20_000

  @task_budget_schema NimbleOptions.new!(
                        total: [type: :pos_integer, required: true],
                        remaining: [type: :pos_integer]
                      )

  @doc """
  Builds an `output_config` map from `effort` and/or `task_budget` options, without a
  response-format constraint.

  ## Options

  #{NimbleOptions.docs(@schema)}
  """
  @spec new(keyword()) :: map()
  def new(opts \\ []) do
    opts = NimbleOptions.validate!(opts, @schema)

    %{}
    |> maybe_put(:effort, opts[:effort])
    |> maybe_put(:task_budget, build_task_budget(opts[:task_budget]))
  end

  @doc """
  Builds an `output_config` that constrains the response to the given JSON Schema. Accepts
  the same `:effort`/`:task_budget` options as `new/1`.

  ## Options

  #{NimbleOptions.docs(@schema)}
  """
  @spec json_schema(map(), keyword()) :: map()
  def json_schema(json_schema, opts \\ []) when is_map(json_schema) do
    opts
    |> new()
    |> Map.put(:format, %{type: "json_schema", schema: json_schema})
  end

  @doc false
  # Validated through NimbleOptions' `{:custom, ...}` hook rather than inline so an
  # out-of-range budget raises the same `NimbleOptions.ValidationError` as every other bad
  # option in this schema, instead of a separate `ArgumentError` callers would have to rescue
  # differently.
  def __validate_task_budget__(task_budget) when is_list(task_budget) do
    case NimbleOptions.validate(task_budget, @task_budget_schema) do
      {:ok, opts} ->
        validate_task_budget_floor(opts)

      # The `{:custom, ...}` contract wants `{:error, message}` — hand back the nested
      # schema's message so NimbleOptions can re-wrap it against the `:task_budget` key.
      {:error, %NimbleOptions.ValidationError{} = error} ->
        {:error, Exception.message(error)}
    end
  end

  def __validate_task_budget__(other) do
    {:error, "expected a keyword list, got: #{inspect(other)}"}
  end

  defp validate_task_budget_floor(opts) do
    total = opts[:total]

    if total < @task_budget_min do
      {:error, "total must be at least #{@task_budget_min} tokens, got: #{total}"}
    else
      {:ok, opts}
    end
  end

  defp build_task_budget(nil), do: nil

  defp build_task_budget(task_budget) do
    %{type: "tokens", total: task_budget[:total]}
    |> maybe_put(:remaining, task_budget[:remaining])
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
