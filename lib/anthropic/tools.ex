defmodule Anthropic.Tools do
  @moduledoc """
  Behaviour for user-defined tools, driving the native Anthropic `tools` API field (JSON
  Schema `input_schema`) rather than a hand-rolled prompt-injection protocol.

  ## Example

      defmodule MyApp.WeatherTool do
        use Anthropic.Tools

        @impl true
        def name, do: "get_weather"

        @impl true
        def description, do: "Get the current weather for a given city."

        @impl true
        def input_schema do
          %{
            "type" => "object",
            "properties" => %{
              "location" => %{"type" => "string", "description" => "City and state, e.g. San Francisco, CA"}
            },
            "required" => ["location"]
          }
        end

        @impl true
        def execute(%{"location" => location}) do
          {:ok, "72F and sunny in \#{location}"}
        end
      end

  Register tools with `Anthropic.Messages.create/2` via the `:tools` option (either tool
  modules or raw wire-shape maps), or drive a full agentic loop with `Anthropic.ToolRunner.run/4`.
  """

  @callback name() :: String.t()
  @callback description() :: String.t()
  @callback input_schema() :: map()
  @callback execute(input :: map()) :: {:ok, String.t() | map()} | {:error, String.t()}

  @doc """
  Optional. Return `true` to send `strict: true` on the tool definition, which guarantees
  `tool_use.input` validates exactly against `input_schema/0` (the schema must set
  `additionalProperties: false` and list every field in `required`). No beta header needed.
  """
  @callback strict() :: boolean()

  @doc """
  Optional. Return a `cache_control` map (see `Anthropic.CacheControl`) to mark this tool
  definition as a prompt-cache breakpoint. Since tools render at the front of the prefix,
  a breakpoint here caches the whole tool list.
  """
  @callback cache_control() :: map()

  @optional_callbacks strict: 0, cache_control: 0

  defmacro __using__(_opts) do
    quote do
      @behaviour Anthropic.Tools
    end
  end

  @doc "Serializes a tool module (or a raw wire-shape map, passed through unchanged) into a `tools` request param entry."
  @spec to_param(module() | map()) :: map()
  def to_param(tool_module) when is_atom(tool_module) do
    # Once per tool, not once per optional callback: `function_exported?/3` answers `false` for
    # a module that simply hasn't been loaded yet (lazy loading in a release), so the module
    # has to be resolved first — but doing it per callback repeated the lookup for no gain.
    Code.ensure_loaded(tool_module)

    %{
      name: tool_module.name(),
      description: tool_module.description(),
      input_schema: tool_module.input_schema()
    }
    |> maybe_put_callback(tool_module, :strict)
    |> maybe_put_callback(tool_module, :cache_control)
  end

  def to_param(%{} = raw_tool_map), do: raw_tool_map

  # Include an optional-callback value only when the tool module implements it *and* returns
  # a value — `strict`/`cache_control` are opt-in, so a tool that doesn't define them (or
  # that returns nil to decline for this build) stays a bare name/description/input_schema
  # entry. Dropping nil here matters because tool params are nested inside the `tools` list,
  # which `Request.build/3`'s top-level nil-rejection never reaches: without this a
  # conditional `def cache_control, do: nil` would put a literal `"cache_control": null` on
  # the wire.
  defp maybe_put_callback(param, tool_module, callback) do
    with true <- function_exported?(tool_module, callback, 0),
         value when not is_nil(value) <- apply(tool_module, callback, []) do
      Map.put(param, callback, value)
    else
      _not_implemented_or_nil -> param
    end
  end
end
