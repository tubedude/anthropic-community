defmodule Anthropic.ToolRunnerTest do
  use ExUnit.Case
  import Mox

  alias Anthropic.{Client, ToolRunner}
  alias AnthropicTest.MockTool

  setup :verify_on_exit!

  setup do
    {:ok, client: Client.new(api_key: "test-key")}
  end

  defp response(status, body),
    do: %Finch.Response{status: status, body: Jason.encode!(body), headers: []}

  defp tool_use_body(tool_calls) do
    %{
      "id" => "msg_1",
      "type" => "message",
      "role" => "assistant",
      "content" =>
        Enum.map(tool_calls, fn {id, name, input} ->
          %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}
        end),
      "model" => "claude-opus-4-8",
      "stop_reason" => "tool_use",
      "usage" => %{"input_tokens" => 10, "output_tokens" => 5}
    }
  end

  defp final_text_body(text) do
    %{
      "id" => "msg_final",
      "type" => "message",
      "role" => "assistant",
      "content" => [%{"type" => "text", "text" => text}],
      "model" => "claude-opus-4-8",
      "stop_reason" => "end_turn",
      "usage" => %{"input_tokens" => 10, "output_tokens" => 5}
    }
  end

  defmodule RaisingTool do
    use Anthropic.Tools

    @impl true
    def name, do: "raising_tool"
    @impl true
    def description, do: "Always raises."
    @impl true
    def input_schema, do: %{"type" => "object", "properties" => %{}}
    @impl true
    def execute(_input), do: raise("kaboom")
  end

  defmodule BadReturnTool do
    use Anthropic.Tools

    @impl true
    def name, do: "bad_return_tool"
    @impl true
    def description, do: "Returns an undeclared value."
    @impl true
    def input_schema, do: %{"type" => "object", "properties" => %{}}
    @impl true
    def execute(_input), do: :not_a_result_tuple
  end

  @doc false
  # Named (not anonymous) so :telemetry doesn't warn about a non-upgradable handler.
  def forward_telemetry(event, measurements, metadata, pid) do
    send(pid, {:telemetry, event, measurements, metadata})
  end

  describe "run/4 tool failure semantics" do
    test "a raising tool becomes an is_error result and the loop continues", %{client: client} do
      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, tool_use_body([{"toolu_1", "raising_tool", %{}}]))}
      end)
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, final_text_body("Recovered."))}
      end)

      assert {:ok, %Anthropic.Messages.Message{stop_reason: "end_turn"}, history} =
               ToolRunner.run(
                 client,
                 [
                   model: "claude-opus-4-8",
                   max_tokens: 100,
                   messages: [%{role: "user", content: "Use the tool"}]
                 ],
                 [RaisingTool]
               )

      assert %{role: "user", content: [result]} = Enum.at(history, 2)
      assert result.is_error == true
      assert result.content =~ "kaboom"
      assert result.content =~ "RuntimeError"
    end

    test "a raising tool emits a tool_error telemetry event so bugs stay observable", %{
      client: client
    } do
      handler = {__MODULE__, :tool_error, self()}

      :telemetry.attach(
        handler,
        [:anthropic, :tool_runner, :tool_error],
        &__MODULE__.forward_telemetry/4,
        self()
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, tool_use_body([{"toolu_1", "raising_tool", %{}}]))}
      end)
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, final_text_body("Recovered."))}
      end)

      {:ok, _message, _history} =
        ToolRunner.run(
          client,
          [
            model: "claude-opus-4-8",
            max_tokens: 100,
            messages: [%{role: "user", content: "Use the tool"}]
          ],
          [RaisingTool]
        )

      assert_receive {:telemetry, [:anthropic, :tool_runner, :tool_error], _measurements,
                      metadata}

      assert metadata.tool == RaisingTool
      assert metadata.tool_name == "raising_tool"
      assert metadata.tool_use_id == "toolu_1"
      # kind/reason/stacktrace follow :telemetry.span/3's exception-metadata convention.
      assert metadata.kind == :error
      assert %RuntimeError{message: "kaboom"} = metadata.reason
      assert is_list(metadata.stacktrace) and metadata.stacktrace != []
    end

    # The rescue is scoped to `execute/1` alone — a tool violating its declared return
    # contract still fails loudly instead of being reported as if the tool had raised.
    test "a tool returning an undeclared value fails loudly", %{client: client} do
      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, tool_use_body([{"toolu_1", "bad_return_tool", %{}}]))}
      end)

      assert_raise FunctionClauseError, fn ->
        ToolRunner.run(
          client,
          [
            model: "claude-opus-4-8",
            max_tokens: 100,
            messages: [%{role: "user", content: "Use the tool"}]
          ],
          [BadReturnTool]
        )
      end
    end
  end

  describe "run/4 with a mid-output fallback" do
    # A tool_use the API voided at the fallback boundary must not be executed: it would fire
    # real side effects for a discarded call, and its tool_result would have no matching
    # tool_use in the replayed turn (which to_param/1 strips), 400ing the next request.
    test "skips the declined model's tool_use and replays a matched turn", %{client: client} do
      fallback_turn = %{
        "id" => "msg_1",
        "type" => "message",
        "role" => "assistant",
        "content" => [
          %{
            "type" => "tool_use",
            "id" => "toolu_declined",
            "name" => "mock_tool",
            "input" => %{}
          },
          %{
            "type" => "fallback",
            "from" => %{"model" => "claude-fable-5"},
            "to" => %{"model" => "claude-opus-4-8"}
          },
          %{"type" => "tool_use", "id" => "toolu_kept", "name" => "mock_tool", "input" => %{}}
        ],
        "model" => "claude-opus-4-8",
        "stop_reason" => "tool_use",
        "usage" => %{"input_tokens" => 10, "output_tokens" => 5}
      }

      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts -> {:ok, response(200, fallback_turn)} end)
      |> expect(:request, fn req, _pool, _opts ->
        # Every tool_result in the follow-up must match a tool_use in the replayed turn.
        %{"messages" => messages} = Jason.decode!(req.body)
        assistant = Enum.find(messages, &(&1["role"] == "assistant"))
        user_turn = List.last(messages)

        replayed_ids =
          for %{"type" => "tool_use", "id" => tid} <- assistant["content"], do: tid

        result_ids = for %{"tool_use_id" => tid} <- user_turn["content"], do: tid

        assert replayed_ids == ["toolu_kept"]
        assert result_ids == ["toolu_kept"]

        {:ok, response(200, final_text_body("done"))}
      end)

      assert {:ok, _message, history} =
               ToolRunner.run(
                 client,
                 [
                   model: "claude-fable-5",
                   max_tokens: 100,
                   messages: [%{role: "user", content: "..."}]
                 ],
                 [MockTool]
               )

      assert %{role: "user", content: [only_result]} = Enum.at(history, 2)
      assert only_result.tool_use_id == "toolu_kept"
    end
  end

  describe "run/4 refusal" do
    test "halts on a refusal without executing tools, capturing stop_details", %{client: client} do
      refusal_body = %{
        "id" => "msg_r",
        "type" => "message",
        "role" => "assistant",
        "content" => [%{"type" => "text", "text" => ""}],
        "model" => "claude-opus-4-8",
        "stop_reason" => "refusal",
        "stop_details" => %{"type" => "refusal", "category" => "cyber"},
        "usage" => %{"input_tokens" => 5, "output_tokens" => 0}
      }

      # Exactly one request: a refusal must terminate the loop with no follow-up call. Mox's
      # verify_on_exit! fails the test if the runner makes a second (unexpected) request.
      Anthropic.MockHTTPAdapter
      |> expect(:request, 1, fn _req, _pool, _opts -> {:ok, response(200, refusal_body)} end)

      assert {:ok, message, history} =
               ToolRunner.run(
                 client,
                 [
                   model: "claude-opus-4-8",
                   max_tokens: 100,
                   messages: [%{role: "user", content: "..."}]
                 ],
                 [MockTool]
               )

      assert message.stop_reason == "refusal"
      assert message.stop_details == %{"type" => "refusal", "category" => "cyber"}
      # Original user turn + the assistant refusal; no user tool_result turn was appended.
      assert length(history) == 2
    end
  end

  describe "run/4 parallel tool ordering" do
    test "returns tool_results in the same order as the tool_use blocks", %{client: client} do
      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok,
         response(
           200,
           tool_use_body([
             {"toolu_1", "mock_tool", %{"param1" => "a", "param2" => 1}},
             {"toolu_2", "mock_tool", %{"param1" => "b", "param2" => 2}}
           ])
         )}
      end)
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, final_text_body("done"))}
      end)

      {:ok, _message, history} =
        ToolRunner.run(
          client,
          [
            model: "claude-opus-4-8",
            max_tokens: 100,
            messages: [%{role: "user", content: "..."}]
          ],
          [MockTool]
        )

      assert %{role: "user", content: [r1, r2]} = Enum.at(history, 2)
      assert r1.tool_use_id == "toolu_1"
      assert r2.tool_use_id == "toolu_2"
    end
  end

  describe "run/4 with a single tool call" do
    test "executes the tool and returns the final text response", %{client: client} do
      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok,
         response(
           200,
           tool_use_body([{"toolu_1", "mock_tool", %{"param1" => "a", "param2" => 1}}])
         )}
      end)
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, final_text_body("All done."))}
      end)

      {:ok, message, history} =
        ToolRunner.run(
          client,
          [
            model: "claude-opus-4-8",
            max_tokens: 100,
            messages: [%{role: "user", content: "Use the tool"}]
          ],
          [MockTool]
        )

      assert %Anthropic.Messages.Message{stop_reason: "end_turn"} = message
      assert [%Anthropic.Messages.Content.Text{text: "All done."}] = message.content

      # history: original user message, assistant tool_use, user tool_result, assistant final
      assert length(history) == 4
      assert Enum.at(history, 0).content == "Use the tool"

      assistant_tool_use = Enum.at(history, 1)
      assert assistant_tool_use.role == "assistant"
      assert [%{type: "tool_use", id: "toolu_1", name: "mock_tool"}] = assistant_tool_use.content

      user_tool_result = Enum.at(history, 2)
      assert user_tool_result.role == "user"

      assert [
               %{
                 type: "tool_result",
                 tool_use_id: "toolu_1",
                 content: "Mock result",
                 is_error: false
               }
             ] = user_tool_result.content
    end
  end

  describe "run/4 with parallel tool calls" do
    test "sends all tool_results for one turn in a single user message", %{client: client} do
      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok,
         response(
           200,
           tool_use_body([
             {"toolu_1", "mock_tool", %{"param1" => "a", "param2" => 1}},
             {"toolu_2", "mock_tool", %{"param1" => "b", "param2" => 2}}
           ])
         )}
      end)
      |> expect(:request, fn req, _pool, _opts ->
        body = Jason.decode!(req.body)
        last_message = List.last(body["messages"])

        assert last_message["role"] == "user"
        assert length(last_message["content"]) == 2
        assert Enum.map(last_message["content"], & &1["tool_use_id"]) == ["toolu_1", "toolu_2"]

        {:ok, response(200, final_text_body("Both done."))}
      end)

      assert {:ok, %Anthropic.Messages.Message{}, _history} =
               ToolRunner.run(
                 client,
                 [
                   model: "claude-opus-4-8",
                   max_tokens: 100,
                   messages: [%{role: "user", content: "Use both"}]
                 ],
                 [MockTool]
               )
    end
  end

  describe "run/4 with an unregistered tool" do
    test "returns an is_error tool_result and the loop continues", %{client: client} do
      Anthropic.MockHTTPAdapter
      |> expect(:request, fn _req, _pool, _opts ->
        {:ok, response(200, tool_use_body([{"toolu_1", "unknown_tool", %{}}]))}
      end)
      |> expect(:request, fn req, _pool, _opts ->
        body = Jason.decode!(req.body)
        last_message = List.last(body["messages"])
        result = List.first(last_message["content"])

        assert result["is_error"] == true
        assert result["content"] =~ "not registered"

        {:ok, response(200, final_text_body("Recovered."))}
      end)

      assert {:ok, %Anthropic.Messages.Message{stop_reason: "end_turn"}, _history} =
               ToolRunner.run(
                 client,
                 [
                   model: "claude-opus-4-8",
                   max_tokens: 100,
                   messages: [%{role: "user", content: "Use unknown"}]
                 ],
                 [MockTool]
               )
    end
  end

  describe "run/4 max_iterations" do
    test "returns an error when the loop never converges", %{client: client} do
      Anthropic.MockHTTPAdapter
      |> stub(:request, fn _req, _pool, _opts ->
        {:ok,
         response(
           200,
           tool_use_body([{"toolu_1", "mock_tool", %{"param1" => "a", "param2" => 1}}])
         )}
      end)

      assert {:error, %Anthropic.Error{type: :tool_runner_max_iterations}} =
               ToolRunner.run(
                 client,
                 [
                   model: "claude-opus-4-8",
                   max_tokens: 100,
                   messages: [%{role: "user", content: "Loop forever"}]
                 ],
                 [MockTool],
                 2
               )
    end
  end
end
