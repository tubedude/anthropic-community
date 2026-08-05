defmodule Anthropic.ToolRunner do
  @moduledoc """
  Drives `Anthropic.Messages.create/2` in a loop, executing tool calls the assistant
  requests until it produces a final answer (`stop_reason` other than `"tool_use"`).

  ## Example

      client = Anthropic.Client.new(api_key: System.fetch_env!("ANTHROPIC_API_KEY"))

      {:ok, message, _history} =
        Anthropic.ToolRunner.run(
          client,
          [model: "claude-opus-4-8", max_tokens: 1024,
           messages: [%{role: "user", content: "What's the weather in Paris?"}]],
          [MyApp.WeatherTool]
        )
  """

  alias Anthropic.{Client, Error}
  alias Anthropic.Messages
  alias Anthropic.Messages.{Message, Content}
  alias Anthropic.Messages.Content.ToolUse

  @default_max_iterations 25

  @doc """
  Runs `client`/`opts` through `Anthropic.Messages.create/2`, executing any requested
  `tools` and feeding results back, until the assistant stops requesting tools (or
  `max_iterations` is exceeded).

  Returns `{:ok, final_message, messages_history}` on success, where `messages_history` is
  the full `messages` param list (including every assistant tool_use turn and user
  tool_result turn) so the caller can continue the conversation. Returns `{:error,
  %Anthropic.Error{}}` if the underlying API call fails or the loop exceeds
  `max_iterations`.
  """
  @spec run(Client.t(), Messages.create_opts(), list(module()), pos_integer()) ::
          {:ok, Message.t(), list(map())} | {:error, Error.t()}
  def run(%Client{} = client, opts, tools, max_iterations \\ @default_max_iterations)
      when is_list(tools) do
    tool_map = Map.new(tools, &{&1.name(), &1})
    messages = Keyword.fetch!(opts, :messages)
    opts = Keyword.put(opts, :tools, tools)

    loop(client, opts, messages, tool_map, max_iterations)
  end

  defp loop(_client, _opts, _messages, _tool_map, 0) do
    {:error, Error.new(:tool_runner_max_iterations, "exceeded max_iterations")}
  end

  defp loop(client, opts, messages, tool_map, remaining) do
    client
    |> Messages.create(Keyword.put(opts, :messages, messages))
    |> advance(client, opts, messages, tool_map, remaining)
  end

  defp advance({:error, _reason} = error, _client, _opts, _messages, _tool_map, _remaining) do
    error
  end

  # `stop_reason: "tool_use"` is the same condition `Message.tool_use?/1` reports; matching it
  # in the head keeps the turn-continues and turn-ends paths as sibling clauses rather than
  # branches nested inside the create/2 result.
  defp advance(
         {:ok, %Message{stop_reason: "tool_use"} = message},
         client,
         opts,
         messages,
         tool_map,
         remaining
       ) do
    tool_results =
      message
      |> Message.tool_uses()
      |> Enum.map(&execute_one(&1, tool_map))

    messages =
      messages ++ [Message.to_param(message), %{role: "user", content: tool_results}]

    loop(client, opts, messages, tool_map, remaining - 1)
  end

  defp advance({:ok, %Message{} = message}, _client, _opts, messages, _tool_map, _remaining) do
    {:ok, message, messages ++ [Message.to_param(message)]}
  end

  defp execute_one(%ToolUse{id: id, name: name, input: input}, tool_map) do
    dispatch(Map.get(tool_map, name), id, name, input)
  end

  # An unregistered tool is a runtime condition, not a code fault — the model named a tool
  # that doesn't exist, so hand that back as an `is_error` result it can see and correct.
  defp dispatch(nil, id, name, _input) do
    error_result(id, "Error: tool #{inspect(name)} is not registered")
  end

  # `ToolRunner` is the boundary between arbitrary tool code and a long-lived conversation,
  # so an exception from `execute/1` becomes an `is_error` result the model can adapt to
  # rather than discarding the whole run. Idiomatic tools raise on ordinary conditions
  # (`File.read!/1`, `Jason.decode!/1`, an HTTP client's bang call), so this is not
  # bug-swallowing — but a `[:anthropic, :tool_runner, :tool_error]` telemetry event fires
  # so genuine bugs stay observable instead of silently looping to `max_iterations`.
  #
  # `else` keeps the rescue scoped to `execute/1` alone: a tool returning something other
  # than the `{:ok, _}`/`{:error, _}` its behaviour declares still fails loudly in
  # `to_result/2` rather than being reported as if the tool itself had raised. Exits and
  # throws are likewise left to propagate — a dying downstream process is not a tool
  # reporting failure.
  defp dispatch(tool_module, id, name, input) do
    tool_module.execute(input)
  rescue
    exception ->
      # `kind`/`reason`/`stacktrace` mirror `:telemetry.span/3`'s exception metadata so generic
      # handlers read this event correctly (`kind` is the ecosystem's `:error | :exit | :throw`,
      # not the exception module — that's `reason.__struct__`). The stacktrace is the whole
      # point of emitting this: without it a FunctionClauseError from deep inside a tool tells
      # an operator nothing.
      :telemetry.execute(
        [:anthropic, :tool_runner, :tool_error],
        %{system_time: System.system_time()},
        %{
          tool: tool_module,
          tool_name: name,
          tool_use_id: id,
          kind: :error,
          reason: exception,
          stacktrace: __STACKTRACE__
        }
      )

      error_result(id, "#{inspect(exception.__struct__)}: #{Exception.message(exception)}")
  else
    result -> to_result(result, id)
  end

  defp to_result({:ok, result}, id), do: ok_result(id, result)
  defp to_result({:error, reason}, id), do: error_result(id, to_string_content(reason))

  defp ok_result(id, result) do
    Content.to_json(%Content.ToolResult{tool_use_id: id, content: to_string_content(result)})
  end

  defp error_result(id, message) do
    Content.to_json(%Content.ToolResult{
      tool_use_id: id,
      content: to_string_content(message),
      is_error: true
    })
  end

  defp to_string_content(result) when is_binary(result), do: result
  defp to_string_content(result), do: Jason.encode!(result)
end
