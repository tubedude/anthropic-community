## 0.6.0 - 2026-10-21

### Security
- Bumped `finch` from `~> 0.23` to `~> 0.24`, pulling in `mint` 1.11.0 and `hpax` 1.1.0 to resolve several CVEs in the HTTP stack:
  - `mint` 1.9.3 → 1.11.0 — fixes CVE-2026-82729 (MEDIUM, quadratic chunk-size parsing DoS), CVE-2026-82728 (HIGH, unbounded status-line / chunk-extension buffering memory DoS), CVE-2026-91043 (HIGH, HPACK cookie memory exhaustion), CVE-2026-82672 (MEDIUM, response smuggling), CVE-2026-92103 (MEDIUM), and CVE-2026-94194 (MEDIUM, non-final chunked framing smuggling).
  - `hpax` 1.0.4 → 1.1.0.

### Added
- Per-request `:betas` option on `Anthropic.Messages.create/2`, `stream/2`, and `count_tokens/2` — a list of beta-flag strings sent as a single comma-joined `anthropic-beta` header, unlocking beta Messages features without touching `Client.default_headers`.
- Top-level `:cache_control` option on `Anthropic.Messages.create/2`, `stream/2`, and `count_tokens/2` (and typed in `create_opts`/`count_tokens_opts`) for automatic prompt caching without marking individual content blocks.
- `Anthropic.OutputConfig.new/1` plus a `:task_budget` option on it and `json_schema/2` — builds token task budgets (beta `task-budgets-2026-03-13`; enforces the 20,000-token minimum).
- `Anthropic.ContextManagement` — builders for server-side compaction (`compact/0`, beta `compact-2026-01-12`) and context editing (`clear_tool_uses/1`, `clear_thinking/0`, beta `context-management-2025-06-27`).
- `Anthropic.Fallbacks` builder and the `Anthropic.Messages.Content.Fallback` response block for server-side refusal fallbacks (beta `server-side-fallback-2026-06-01`).
- Optional `strict/0` and `cache_control/0` callbacks on the `Anthropic.Tools` behaviour — typed tool modules can now emit `strict: true` (guaranteed-schema tool use) and a `cache_control` breakpoint, not just raw wire maps.
- `Anthropic.Messages.Message` now carries `:stop_details` — the structured refusal metadata (`category`/`explanation`) the API returns alongside `stop_reason: "refusal"`, captured both from a non-streaming response and folded from `message_delta` while streaming.

### Changed
- **`Anthropic.ToolRunner` no longer aborts a run when a tool's `execute/1` raises.** The exception becomes an `is_error` tool_result Claude can see and adapt to. Idiomatic tools raise on ordinary conditions (`File.read!/1`, `Jason.decode!/1`, an HTTP client's bang call), and discarding a 20-turn conversation — along with the history a caller needs to resume — because one of them raised is the wrong trade. A new `[:anthropic, :tool_runner, :tool_error]` telemetry event (metadata: `tool`, `tool_name`, `tool_use_id`, `kind`, `error`) fires on each rescued exception so genuine bugs stay observable rather than looping silently to `max_iterations`. Exits and throws still propagate.
- A tool returning a value other than its declared `{:ok, _}`/`{:error, _}` still fails loudly, but now raises `FunctionClauseError` (from the new `to_result/2`) rather than `CaseClauseError`.
- `Anthropic.Messages.StreamEvent.decode/2` now surfaces a well-formed SSE frame whose top-level `type` isn't modeled yet as `%Anthropic.Messages.StreamEvent.Unknown{}` (ignored by `StreamAccumulator`) instead of a terminal decode error — a future event type such as `tool_change` no longer taints an otherwise-valid stream.
- `Anthropic.Messages.Content.from_json/1` decodes a `"fallback"` block into the new `Content.Fallback` struct instead of passing it through as a raw map; `Message.to_param/1` strips the declined model's internal blocks from before a mid-output fallback marker (the API rejects them on replay); and `Message.tool_uses/1` applies the same filter, so `Anthropic.ToolRunner` never executes a `tool_use` the API voided at that boundary. None of this is reachable without the `server-side-fallback-2026-06-01` beta introduced in this release.
- `Anthropic.ToolRunner` tool dispatch and its turn loop are now expressed as pattern-matched function clauses rather than nested `case`/`if` expressions. No behavior change beyond the two items above.

### Fixed
- `Anthropic.Messages.StreamAccumulator` now accumulates `citations_delta` events onto the owning `Text` block — a streamed cited response previously dropped its citations silently (the non-streaming path already decoded them).

### Upgrading from 0.5.1

No API was removed or narrowed: every 0.5.1 call site compiles and behaves the same, a tool written against 0.5.1 serializes identically, and `Anthropic.OutputConfig.json_schema/1,2` returns exactly what it did before. Four behavior differences are worth knowing about:

1. **A raising tool no longer halts the run.** If you relied on the exception propagating to abort, check `is_error` on the tool_result (or subscribe to the new telemetry event) instead.
2. **Unknown stream events arrive as `%StreamEvent.Unknown{}`.** If you `case` over stream events without a catch-all clause, add one — previously an unmodeled event arrived as `%StreamEvent.Error{}` (and terminated the stream).
3. **Streamed cited responses now populate `Text.citations`.** Assertions expecting `nil` there will need updating.
4. **An undeclared tool return raises `FunctionClauseError`,** not `CaseClauseError`.
5. **A tool module that already had an unrelated public `strict/0` or `cache_control/0`** will now have its return value serialized into the tool definition, since those names became optional `Anthropic.Tools` callbacks. Rename the function if it wasn't meant for the wire (a `nil` return is ignored).

## 0.5.1 - 2026-08-01

### Security
- Bumped `finch` from `~> 0.18` to `~> 0.23`, pulling in patched transitive dependencies that resolve several CVEs in the HTTP stack:
  - `mint` 1.5.2 → 1.9.3 — fixes CVE-2026-58229 (HIGH, unbounded HTTP/1 response-header/chunked-trailer accumulation → memory-exhaustion DoS), CVE-2026-56810, CVE-2026-49753, CVE-2026-59249, and CVE-2026-59246.
  - `hpax` 0.1.2 → 1.0.4 — fixes CVE-2026-58226 (HIGH, unauthenticated DoS via unbounded HPACK integer decoding).
- Added a scheduled (weekly) `mix hex.audit` CI job so newly-published advisories against dependencies are caught over time, not only on push.

### Added
- A `user-agent: anthropic-community-elixir/<version>` header is now sent with every request (`HTTPTransport.base_headers/1`, the single place shared by every resource, streaming included; supersedes [#1](https://github.com/tubedude/anthropic-community/pull/1)). This was documented under 0.5.0 but the code landed after the 0.5.0 tag, so it actually ships here.

### Changed
- Refreshed remaining dependencies to their latest compatible releases (`jason` 1.4.5, `mime` 2.0.7, `telemetry` 1.4.2, `nimble_options` 1.1.1, `mox` 1.2.0, `ex_doc` 0.40.3).

## 0.5.0 - 2026-07-10

Complete rewrite into an official-SDK-style client. Breaking change across the entire public API — no compatibility shims.

### Security
- `Anthropic.Client` no longer prints `api_key` via `inspect/1` (`@derive {Inspect, except: [:api_key]}`) — previously any crash report, `Logger` metadata, or `IO.inspect`/`dbg` of a client struct leaked the raw key.
- `Anthropic.Batches.results/2` now refuses to follow a `results_url` whose host doesn't match `Client.base_url`, so a tampered/malicious API response can't redirect the client's `x-api-key` to an attacker-controlled host.
- `Anthropic.HTTPTransport.Retry.delay_ms/2` now caps `retry-after-ms` at 60 seconds (matching the existing cap on the `retry-after` seconds header) — previously an unbounded header value could block a caller indefinitely via `Process.sleep`.
- `Anthropic.HTTPTransport.Multipart` now strips CR/LF from a caller-supplied `:content_type` (as it already did for `name`/`filename`), preventing header injection via `Anthropic.Files.create/3`/`create_from_binary/4`.

### Fixed
- `Anthropic.Messages.Content.Image.process_image/2` now checks a `:path` input's file size against the API's 5MB image limit via `File.stat/1` before reading it into memory, instead of buffering the whole file first.
- `Anthropic.Batches`/`Anthropic.Files` now `URI.encode/1` path segments built from a caller-supplied id (matching `Anthropic.Models.retrieve/2`, which already did).

### Changed
- Collapsed `Anthropic.HTTPTransport`'s duplicated `send_request`/`send_raw` request-attempt-and-retry loops into one (`send_raw`), removing a documented "keep both in sync" maintenance hazard.
- `mix.exs`: added `docs: [main: "readme", extras: [...]]` config so HexDocs gets a proper landing page; `package()` now declares `files:`, `maintainers:`, and a changelog link. Added a top-level `LICENSE` file (Apache-2.0).

### Added
- `:telemetry.span/3` around every `Anthropic.HTTPTransport` request attempt (`[:anthropic, :http, :request, :start/:stop/:exception]`), covering `create/2`, `count_tokens/2`, `Models`, `Batches`, and `Files` uniformly since they all funnel through the shared transport layer. Metadata includes `method`, `url`, `attempt` (retry count), and the resulting `status`.
- `Anthropic.Client` struct (`Client.new/1`), replacing `Anthropic.Config` and the implicit pipeline configuration.
- Typed content blocks: `Anthropic.Messages.Content.{Text, ToolUse, ToolResult, Thinking, RedactedThinking, Image}`.
- Native tool use via the API's real `tools`/`tool_use`/`tool_result` protocol. `Anthropic.Tools` (JSON Schema `input_schema/0`) replaces `Anthropic.Tools.ToolBehaviour`. `Anthropic.ToolRunner.run/4` drives the full agentic loop, replacing the hand-rolled XML-in-system-prompt hack.
- Streaming: `Anthropic.Messages.stream/2` returns a lazy `Stream` of typed `Anthropic.Messages.StreamEvent` structs; `Anthropic.Messages.stream_to_message/1` folds a stream into a final `Message`.
- `Anthropic.Messages.count_tokens/2` (`POST /v1/messages/count_tokens`).
- `Anthropic.Error` — a unified error struct/exception mirroring the API's error taxonomy, with `retryable?/1`.
- Automatic retries with exponential backoff (capped at 8s) and jitter on `408`/`409`/`429`/`5xx`, honoring `retry-after-ms`/`retry-after` and a server-sent `x-should-retry` override, shared by `create/2`, `stream/2`, and `count_tokens/2`.
- `Anthropic.Models` and `Anthropic.Batches` resources, including `Batches.delete/2` and cursor-based auto-pagination (`Models.list_all/2`, `Batches.list_all/2` — lazy `Stream`s that transparently walk pages via `after_id`/`last_id`, backed by the new `Anthropic.Pagination` helper).
- Prompt caching: `Anthropic.CacheControl.ephemeral/1` builds a `cache_control` map; attach it to a `Text`/`Image`/`ToolUse`/`ToolResult` content block's `:cache_control` field.
- Extended thinking request config: `Anthropic.Thinking.enabled/1`, `.adaptive/1`, `.disabled/0` build a `:thinking` param for `Messages.create/2`/`stream/2`.
- Structured outputs: `Anthropic.OutputConfig.json_schema/2` builds an `:output_config` param constraining the response to a given JSON Schema.
- PDF/document content blocks: `Anthropic.Messages.Content.Document` — `process_document/3` (local PDF), `from_url/2`, `from_text/2`, `from_content/2`.
- Citations: typed response-side citation structs (`Anthropic.Messages.Content.Citation.{CharLocation, PageLocation, ContentBlockLocation, SearchResultLocation, WebSearchResultLocation}`), decoded from a `Text` block's `:citations` list instead of raw maps and re-encoded correctly if replayed into a later request. Request-side config is the existing `citations: %{enabled: true}` option on `Document`.
- Server tools (web search, web fetch, code execution, bash, text editor, memory) — executed by Anthropic server-side, no client `execute/1` needed: `Anthropic.Tools.{WebSearch, WebFetch, CodeExecution, Bash, TextEditor, Memory}` build each tool's versioned wire shape (`version:` defaults to latest, overridable). Results decode into `Anthropic.Messages.Content.{ServerToolUse, WebSearchToolResult, WebFetchToolResult, CodeExecutionToolResult, BashCodeExecutionToolResult, TextEditorCodeExecutionToolResult}` — `ServerToolUse` is distinct from `ToolUse` so `Anthropic.ToolRunner` never tries to dispatch a server-tool invocation to a client-side tool. Computer use and the MCP connector are beta-only and not yet supported.
- `Anthropic.Files` resource (beta — automatically sends the required `anthropic-beta: files-api-2025-04-14` header): `create/3` (local path), `create_from_binary/4`, `list/2`, `list_all/2`, `retrieve/2`, `download/2`, `delete/2`. Backed by new `multipart/form-data` support in `Anthropic.HTTPTransport` (`post_multipart/4`, `get_binary/3`, `Anthropic.HTTPTransport.Multipart` encoder) and `get/3`/`delete/3` overloads accepting per-request extra headers.
- Added `nimble_options` and `mime` as dependencies — `nimble_options` validates `CacheControl`/`Thinking`/`OutputConfig`/server-tool option shapes with clear error messages; `mime` guesses a file's content-type from its extension in `Files.create/3`.

### Removed
- `Anthropic` pipeline API (`new/1`, `add_user_message/2`, `request_next_message/1`, `process_invocations/1`, etc).
- `Anthropic.Config`, `Anthropic.Messages.Request`/`Response` (old pipeline versions), `Anthropic.HTTPClient`, `Anthropic.Tools.ToolBehaviour`, `Anthropic.Tools.Utils` (XML tool-calling).

## 0.4.3 - 2024-03-15

### Fixed
- Fixed inconsistency in storing messages in `Anthropic.Request` 

## 0.4.2 - 2024-03-15

### Fixed
- Prevent to add system message when no `Anthropic.Tools.ToolBehaviour` is registered.

## 0.4.1 - 2024-03-15

### Improved
- Removed GenServer from `Anthropic.Config`. It will be created from `Application.get_env` or from the supplied options.
- Added Mox to test environment.
- Increased test coverage.

### Breaking change
- Changed the tool field type to MapSet

### Improved
- Better system function concatenation with tools description
- Moved List.reverse from messages to Jason.Encoder implementation.

## 0.4.0 - 2024-03-13

### Improved
- Added tools handling. Now you can register tools that the AI can call, and these calls are automaticaly captured.

### Fixed
- The way Messages.content was being generated

### Minor
- Moved Response parsing to Request module.

### Breaking change
- Replaced `Anthropic.add_image/2` with `Anthropic.add_user_image/2`

## 0.3.0 - 2024-03-12

### Improved
- Included telemetry
- Added threatment of nil `api_key`

## 0.2.1 - 2024-03-11

### Fixed
- Removed guard that would not allow assistant message to be added to request
- Process response with Jason.decode.

### Improved
- Added type annotations to documentatio

## 0.2.0 - 2024-03-11

### Improved
- Added support for image content
