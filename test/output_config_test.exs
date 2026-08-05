defmodule Anthropic.OutputConfigTest do
  use ExUnit.Case, async: true

  alias Anthropic.OutputConfig

  @json_schema %{
    "type" => "object",
    "properties" => %{"answer" => %{"type" => "string"}},
    "required" => ["answer"]
  }

  describe "json_schema/2" do
    test "with no opts" do
      assert OutputConfig.json_schema(@json_schema) == %{
               format: %{type: "json_schema", schema: @json_schema}
             }
    end

    test "with an effort level" do
      assert OutputConfig.json_schema(@json_schema, effort: "high") == %{
               format: %{type: "json_schema", schema: @json_schema},
               effort: "high"
             }
    end

    test "raises on an invalid effort level" do
      assert_raise NimbleOptions.ValidationError, fn ->
        OutputConfig.json_schema(@json_schema, effort: "extreme")
      end
    end

    test "raises when the schema is not a map" do
      assert_raise FunctionClauseError, fn -> OutputConfig.json_schema("not a map") end
    end

    test "carries a task_budget alongside the format" do
      assert OutputConfig.json_schema(@json_schema, task_budget: [total: 64_000]) == %{
               format: %{type: "json_schema", schema: @json_schema},
               task_budget: %{type: "tokens", total: 64_000}
             }
    end
  end

  describe "new/1" do
    test "empty by default" do
      assert OutputConfig.new() == %{}
    end

    test "effort only, no format" do
      assert OutputConfig.new(effort: "xhigh") == %{effort: "xhigh"}
    end

    test "builds a token task_budget with an optional remaining" do
      assert OutputConfig.new(task_budget: [total: 64_000, remaining: 40_000]) == %{
               task_budget: %{type: "tokens", total: 64_000, remaining: 40_000}
             }
    end

    test "raises when the task_budget total is below the 20k minimum" do
      assert_raise NimbleOptions.ValidationError, ~r/at least 20000 tokens/, fn ->
        OutputConfig.new(task_budget: [total: 1_000])
      end
    end

    test "raises when task_budget isn't a keyword list" do
      assert_raise NimbleOptions.ValidationError, fn ->
        OutputConfig.new(task_budget: 64_000)
      end
    end

    test "raises when task_budget is missing its required total" do
      assert_raise NimbleOptions.ValidationError, fn ->
        OutputConfig.new(task_budget: [remaining: 10_000])
      end
    end
  end
end
