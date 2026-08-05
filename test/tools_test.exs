defmodule Anthropic.ToolsTest do
  use ExUnit.Case, async: true

  alias Anthropic.Tools

  defmodule PlainTool do
    use Anthropic.Tools

    @impl true
    def name, do: "get_weather"
    @impl true
    def description, do: "Get the weather."
    @impl true
    def input_schema, do: %{"type" => "object", "properties" => %{}}
    @impl true
    def execute(_input), do: {:ok, "sunny"}
  end

  defmodule StrictTool do
    use Anthropic.Tools

    @impl true
    def name, do: "book_flight"
    @impl true
    def description, do: "Book a flight."

    @impl true
    def input_schema do
      %{
        "type" => "object",
        "properties" => %{"destination" => %{"type" => "string"}},
        "required" => ["destination"],
        "additionalProperties" => false
      }
    end

    @impl true
    def execute(_input), do: {:ok, "booked"}

    @impl true
    def strict, do: true

    @impl true
    def cache_control, do: %{type: "ephemeral"}
  end

  # Implements both optional callbacks but declines caching for this build by returning nil —
  # the shape a tool takes when the breakpoint is conditional on runtime config.
  defmodule NilOptOutTool do
    use Anthropic.Tools

    @impl true
    def name, do: "conditional_tool"
    @impl true
    def description, do: "Opts out of caching."
    @impl true
    def input_schema, do: %{"type" => "object", "properties" => %{}}
    @impl true
    def execute(_input), do: {:ok, "ok"}

    @impl true
    def strict, do: false

    @impl true
    def cache_control, do: nil
  end

  describe "to_param/1" do
    test "a plain tool emits only name/description/input_schema" do
      param = Tools.to_param(PlainTool)

      assert param == %{
               name: "get_weather",
               description: "Get the weather.",
               input_schema: %{"type" => "object", "properties" => %{}}
             }

      refute Map.has_key?(param, :strict)
      refute Map.has_key?(param, :cache_control)
    end

    test "a tool implementing the optional callbacks emits strict and cache_control" do
      param = Tools.to_param(StrictTool)
      assert param.strict == true
      assert param.cache_control == %{type: "ephemeral"}
      assert param.name == "book_flight"
    end

    test "a raw wire-shape map is passed through unchanged" do
      raw = %{"type" => "web_search_20260209", "name" => "web_search"}
      assert Tools.to_param(raw) == raw
    end

    # Tool params are nested inside the `tools` list, which Request.build/3's top-level
    # nil-rejection never reaches — so a conditional callback returning nil must be dropped
    # here or it reaches the wire as an explicit `"cache_control": null`.
    test "an optional callback returning nil is omitted rather than serialized as null" do
      param = Tools.to_param(NilOptOutTool)

      refute Map.has_key?(param, :cache_control)
      assert param.strict == false
      refute Jason.encode!(param) =~ "null"
    end
  end
end
