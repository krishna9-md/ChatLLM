# ChatLLM

ChatLLM is an open-source Android AI client built with Flutter. It connects directly from your phone to LLM APIs (OpenAI, Anthropic Claude, or OpenAI-compatible gateways) using your own API keys, with no middleman proxy servers.

The interface follows a dark monospace terminal layout inspired by CLI tools like Aider and Claude Code: compact attachment chips, inline token/cache telemetry, collapsible thinking blocks, and no chat bubbles.

[English](README.md) | [Bahasa Indonesia](README-id.md)

---

## Table of Contents

- [Design Philosophy](#design-philosophy)
- [Screenshots](#screenshots)
- [Features](#features)
  - [Providers & Model Management](#providers--model-management)
  - [Thinking & Reasoning Effort](#thinking--reasoning-effort)
  - [Web Search, Datasheet Fetch & Research Modes](#web-search-datasheet-fetch--research-modes)
  - [Files, Video, Images & Tabular Data](#files-video-images--tabular-data)
  - [Code Interpreter & Artifacts Sandbox](#code-interpreter--artifacts-sandbox)
  - [Session Management & Context Control](#session-management--context-control)
  - [Background Streaming on Android](#background-streaming-on-android)
  - [Local Storage, Backup & Security](#local-storage-backup--security)
  - [Interface & Slash Commands](#interface--slash-commands)
- [Architecture](#architecture)
  - [Tech Stack](#tech-stack)
  - [Project Structure](#project-structure)
  - [Request Flow](#request-flow)
  - [Technical Notes](#technical-notes)
- [License](#license)

---

## Design Philosophy

ChatLLM is **not** meant to be a mobile coding agent that edits git repositories or writes full applications from a phone. Navigating directory trees and patching multi-file codebases on a touchscreen is cramped and impractical.

It is built for what works well on a phone: **technical research, reading datasheets or docs, and thinking through problems in long-form discussion**.

1. **No silent history truncation**
   Many mobile chat apps quietly drop or summarize older turns in the background to save server costs. ChatLLM keeps your conversation history intact up to the model's context window. When you want to trim context, you trigger `/compact` manually.

2. **Grounded search over raw model recall**
   Smaller or cheaper models (such as Gemini Flash, Claude Haiku, or DeepSeek) often guess wrong when asked for specific specs or recent facts from memory alone. Pairing them with targeted `web_search` and `web_fetch` (including multi-page PDF datasheet extraction) lets the model focus on reading and cross-checking retrieved material rather than guessing.

3. **Direct API access (BYOK)**
   Requests go straight from the device to official endpoints or your own gateway/proxy. Conversation logs stay on your phone in SQLite.

4. **Readable monospace layout**
   Long technical answers, tables, math notation, and code blocks are formatted for reading on a small screen—with one-tap copy, compact file descriptors, and LaTeX-to-Unicode conversion for inline symbols.

5. **Client-side execution**
   Search calls, PDF and video preprocessing, JavaScript math execution, diagram rendering, and vault encryption all run locally on Android.

---

## Screenshots

### Research, Thinking & Analysis

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/image/chat-technical-discussion.jpg" width="220" alt="Technical discussion and 2-layer HUD" /><br />
      <sub>Long-form technical discussion &amp; 2-layer HUD</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/datasheet-table-analysis.jpg" width="220" alt="Datasheet analysis and comparison table" /><br />
      <sub>Datasheet lookup &amp; calculation table</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/thinking-and-telemetry.jpg" width="220" alt="Collapsible thinking block and token telemetry" /><br />
      <sub>Thought process accordion &amp; cache telemetry</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <img src="docs/image/web-search-tool-card.jpg" width="220" alt="Web search tool card" /><br />
      <sub><code>web_search</code> tool card (intent, query, output)</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/evidence-inspector.jpg" width="220" alt="Evidence inspector modal" /><br />
      <sub>Evidence inspector with source &amp; token filter</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/csv-attachment-and-interpreter.jpg" width="220" alt="CSV attachment and code interpreter" /><br />
      <sub>CSV attachment chip &amp; <code>code_interpreter</code></sub>
    </td>
  </tr>
</table>

### Code Output & Settings

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/image/code-interpreter-output.jpg" width="220" alt="Code interpreter JS output" /><br />
      <sub>Local JS <code>code_interpreter</code> output</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/image/settings-tools-search.jpg" width="220" alt="Search engine and context density settings" /><br />
      <sub>Search engine, depth &amp; context density settings</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/image/settings-themes.jpg" width="220" alt="Terminal CLI theme selector" /><br />
      <sub>8 developer terminal themes</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/image/settings-vault-backup.jpg" width="220" alt="Encrypted local vault backup" /><br />
      <sub>Local AES-256-GCM vault backup &amp; restore</sub>
    </td>
  </tr>
</table>

---

## Features

### Providers & Model Management

- **Supported providers**:
  - **Anthropic**: Native Messages API support (including hybrid thinking and prompt caching headers).
  - **OpenAI**: Native Chat Completions support.
  - **Custom gateways**: Any OpenAI-compatible endpoint (OpenRouter, LiteLLM, Ollama, Groq, DeepSeek API, 9router, or self-hosted proxies).
- **Session continuity**: Sends session affinity headers (`X-Session-Id`, `session-id`, `x-session-affinity`) and continuity fields so gateways and load balancers can preserve routing and prompt cache state.
- **User-managed model registry (`/model`)**: No hardcoded model list. Add, remove, or switch models in Settings or directly in chat via `/model` or tapping the model chip in the top HUD.

### Thinking & Reasoning Effort

- **Reasoning accordion**: Captures thinking traces in a collapsible `Thought process` block with one-tap copy and a blinking cursor while streaming.
- **Per-model effort profile (`/effort`)**: Inspired by Kilo's per-model variant config. Each model remembers its own effort (`default`, `none`, `adaptive`, `low`, `medium`, `high`, `xhigh`, `max`) and thinking budget mode (`auto`, `adaptive`, `manual`).
- **`default` passthrough mode**: When set to `default`, ChatLLM does not inject `reasoning_effort`, `thinking`, or `output_config` into the request body. Models with server-side or alias-encoded effort keep their upstream behavior untouched while thinking traces are still captured from the stream.
- **Truncation notice**: If generation stops with `finish_reason: "length"` before finishing the answer, a note appears in the footer suggesting a higher `max_output_tokens` setting.

### Web Search, Datasheet Fetch & Research Modes

- **Client-side tool loop**: When enabled, the model decides during generation whether to call tools (`web_search`, `web_fetch`, `code_interpreter`, or workspace tools). ChatLLM executes them on the device, returns the output, and continues the turn without a hard 5-step cap. You can abort anytime via the Stop button (`CancelToken`).
- **Dual search engines (`web_search`)**:
  - **Tavily Search**: `Standard` (`basic`, 1 credit) or `Deep` (`advanced`, 2 credits, with raw content chunks). Live quota check via `GET https://api.tavily.com/usage`.
  - **Exa AI**: `Fast` or `Neural` search with local request counter and `HTTP 402` balance notice.
  - **Context density setting**: Configurable between `compact`, `balanced` (default), and `full` to control how much text per search/fetch result is injected into context.
  - **URL & boilerplate cleanup**: Strips tracking query params (`utm_*`, `gclid`, `fbclid`, `spm`, etc.), drops cookie/nav boilerplate, and caps duplicate entries per domain.
- **Enhanced `web_fetch` for docs & datasheets**:
  - Extracts structured Markdown tables from HTML pages.
  - Downloads and parses multi-page PDF datasheets directly via `syncfusion_flutter_pdf` (up to 25 MB / 1.2M characters) with `--- [Page X/Y] ---` markers.
  - Supports `offset`, `max_chars` pagination, and in-document `query` search so the model can jump to specific sections (e.g. pinouts, register maps, electrical specs) without blowing up context.
  - Caches fetched URLs in memory for 15 minutes (up to 10 entries) for fast follow-up pagination or queries.
- **Deep Research mode (`/deep`)**: Guided multi-phase workflow that breaks a topic into sub-queries, runs sequential searches/fetches, cross-checks sources, and compiles a cited summary.
- **Shopping & price check (`/shop`)**: Guided workflow for comparing product listings, separating main units from spare parts/accessories, flagging suspicious price anomalies, and summarizing seller tiers and low-star review complaints. Avoids fabricating local listings when an item is not found.
- **Evidence & Citation Inspector**: Any response that used `web_search` or `web_fetch` shows an `[Inspect Evidence]` action to view raw source snippets, domains, links, and token counts with keyword filtering.

### Files, Video, Images & Tabular Data

- **Universal file picker**: Attach source code, Markdown, plain text, PDFs, CSV/TSV, images, videos, or archives without extension locks.
- **XML attachment framing**: Attachments use `<attachment filename="..." size="..." type="...">` blocks so file contents do not leak into the user prompt UI, and extraction supports up to 1,000,000 characters (~250k tokens) for full documents.
- **PDF & code**: PDFs are parsed client-side (`syncfusion_flutter_pdf`); code and text files are read as UTF-8. Large `.md`/`.txt` previews (>35k chars) render the first chunk immediately with a `[Load Full File]` toggle.
- **Adaptive CSV/TSV sampling**:
  - Files with ≤ 50 rows are passed in full.
  - Files with > 50 rows are sampled into column metadata + first 5 rows + last 2 rows, reducing prompt token usage significantly while keeping the full raw dataset in memory for `code_interpreter`.
- **Images**: Camera capture and multi-image gallery selection (`pickMultiImage`). Images are resized to max 800×800 (75% JPEG) before Base64 storage and API dispatch. SVG files are read as XML text.
- **Hybrid video attachment**: Supports native Android Media3 compression, smart keyframe extraction, or auto selection, plus an in-app preview player before sending.
- **Binary/media descriptors**: Large unsupported binaries (`.zip`, `.bin`, `.mp3`, etc.) are attached as metadata descriptors (path, size, type) rather than raw bytes so SQLite stays within Android's 2 MB `CursorWindow` limit.

### Code Interpreter & Artifacts Sandbox

- **Headless JS `code_interpreter`**: Runs JavaScript in a pre-warmed headless WebView runtime on the device for exact math, statistics, amortization, or data aggregation.
  - Includes built-in helpers: `getAttachedFile(name)`, `parseCsv(text, delimiter)`, and `console.log(...)`.
  - Sequential execution queue with a 7-second watchdog timeout that recycles the runtime if a script hangs.
- **Claude-style tool cards**: Tool calls display intent, collapsible input/output blocks, execution status, and one-tap copy.
- **Live Artifacts Sandbox & Mermaid viewer**:
  - Detects `<antArtifact>` containers and `html`, `svg`, `jsx`, `tsx`, `react`, or `mermaid` code blocks.
  - Renders HTML/CSS/JS, SVG, React 18 (via Babel standalone), Tailwind CSS, Lucide icons, and Chart.js inside an isolated bottom-sheet WebView with touch scroll, zoom, console log capture, and direct save via Android Storage Access Framework (SAF).
  - Renders Mermaid diagrams (`flowchart`, `sequenceDiagram`, `classDiagram`, `stateDiagram`, `erDiagram`, `gantt`, `gitGraph`, `mindmap`) offline with pinch/pan and `.mmd`/`.svg` export.
- **Session workspace**: Each session has an isolated directory (`workspaces/{sessionId}/`) with `list_workspace_files`, `read_file`, `search_file`, `edit_file` (exact string replacement), and `write_file`. Generated artifacts are saved there and can be browsed, previewed, imported, or exported from the `[files]` explorer.

### Session Management & Context Control

- **Session compaction (`/compact`)**: Distills earlier messages into a technical checkpoint summary. Old messages remain visible in SQLite for scrolling, while subsequent API requests start from the checkpoint.
- **Context Anchors**: Long-press any message to pin it as a Context Anchor. Anchors are injected into the system prompt layer so they persist across compaction and long threads.
- **Session forking**: Fork an entire session from the AppBar/Drawer or branch from a specific turn (`Fork from here`) in a local SQLite transaction.
- **Turn controls**: Reuse past user prompts (`reuse`), regenerate assistant responses (`retry`), inline retry on API errors, and delete confirmation for sessions.
- **Markdown export & sharing**: Save the full session transcript (prompts, thinking traces, tool logs, citations, token metrics) directly to storage via SAF or share via a temporary file Content URI (`share_plus`) to avoid Android's 1 MB Binder IPC limit.

### Background Streaming on Android

- **Foreground service (`StreamingService.kt`)**: Runs a `dataSync` foreground service while streaming so Android does not kill active HTTP connections when the app is minimized.
- **Termux-style persistent WakeLock**: Optional manual `[WAKELOCK]` toggle in the HUD, drawer, and settings that holds `PARTIAL_WAKE_LOCK` and `WIFI_MODE_FULL_LOW_LATENCY` with an ongoing notification and a `[Release WakeLock]` action button.
- **Permissions & Doze exemption**: Handles Android 13+ `POST_NOTIFICATIONS` runtime permission and provides a 1-tap `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` toggle in Settings.
- **Auto-reconnect & partial save**: Retries transient socket drops and preserves any partial text/thinking already streamed into SQLite with an interruption marker if recovery fails.

### Local Storage, Backup & Security

- **SQLite with WAL mode**: Concurrent-safe local storage with defensive type parsing and `Completer`-gated initialization.
- **API key storage**: Uses `flutter_secure_storage` (Android Keystore) with a local fallback backup layer so keys survive APK upgrades.
- **Encrypted local vault backup (`.chatllm` / `.json`)**:
  - Exports sessions, messages, preferences, and workspace files without cloud sync.
  - Optional AES-256-GCM encryption using a user master password (PBKDF2-SHA256, 10,000 iterations) offloaded to a background `Isolate` (`compute()`) to avoid UI freezes on large databases.
  - Restores in 500-item `txn.batch()` chunks with **Merge** or **Replace All** modes.

### Interface & Slash Commands

- **2-layer Tmux-style statusline HUD**:
  - **Layer 1**: Active persona, model chip, active search engine, workspace file count, and active mode badges (anchors, WakeLock, `/deep`, `/shop`).
  - **Layer 2**: Context token meter (`ctx: ...`) and prompt cache hit rate (`cache: ...%`).
- **Built-in personas**: `General Assistant`, `Coding Assistant`, `Hardware & Embedded Engineer`, `Maker & Hardware Prototyper`, `Deep Research Agent`, `Polyglot Translator`, and `Creative Writer`.
- **8 terminal themes (`/theme`)**: `Default Flat`, `Dracula`, `Nord`, `Monokai`, `Solarized Dark`, `Cyber Neon`, `Gruvbox`, and `Catppuccin`.
- **Inline math & links**: Converts common LaTeX math notation outside code blocks to Unicode glyphs and opens Markdown/citation links in the device's default browser (`url_launcher`).
- **Slash command palette (`/`)**:
  - `/deep <query>` — Run multi-phase research workflow
  - `/shop <item>` — Run marketplace price and listing verification
  - `/compact` — Summarize conversation history into a checkpoint
  - `/model [name]` — Open model picker or switch model directly
  - `/effort [level]` — Set reasoning effort for the active model
  - `/theme [name]` — Switch terminal color palette
  - `/clear` — Start a new session
  - `/help` — Show available commands

---

## Architecture

### Tech Stack

| Layer | Package / Component | Purpose |
|---|---|---|
| Framework | Flutter (Dart 3.x) | Android UI & client runtime |
| State Management | `flutter_riverpod` | Reactive state & provider injection |
| HTTP & Streaming | `dio` | SSE streaming & `CancelToken` abort |
| Local Database | `sqflite` | SQLite storage (WAL mode, batched transactions) |
| Key Storage | `flutter_secure_storage` | Android Keystore-backed API key storage |
| Cryptography | `encrypt`, `crypto` | AES-256-GCM + PBKDF2 vault in `Isolate` |
| PDF Parsing | `syncfusion_flutter_pdf` | Client-side text extraction from PDFs |
| WebView & JS Runtime | `webview_flutter`, `webview_flutter_android` | Artifacts sandbox, Mermaid viewer & `code_interpreter` |
| File & Share | `file_picker`, `share_plus`, `url_launcher` | SAF save/pick, Content URI sharing & browser links |
| Media | `image_picker`, `androidx.media3` (Kotlin) | Camera/gallery & native video compression/keyframes |
| Android Native | Kotlin (`StreamingService.kt`) | Foreground service, `WakeLock`, `WifiLock` |

### Project Structure

```text
lib/
├── core/
│   ├── constants/          # Storage keys, defaults, limits
│   ├── database/           # SQLite CRUD, WAL setup, batch operations
│   ├── security/           # Secure storage & SharedPreferences wrapper
│   ├── services/           # Document, video, workspace, thinking, backup & lock services
│   ├── theme/              # 8 CLI terminal color palettes
│   └── utils/              # LaTeX-to-Unicode preprocessor
├── features/
│   ├── agents/models/      # Persona presets
│   ├── chat/               # Chat models, Riverpod ChatNotifier, ChatScreen & HUD
│   ├── providers/adapters/ # Base, OpenAI-compatible, and Anthropic adapters
│   ├── settings/           # Tabbed settings (Providers, Reasoning, Tools, Theme/Backup)
│   └── tools/              # web_search, web_fetch, code_interpreter, workspace tools
└── main.dart
```

### Request Flow

```text
User Prompt + Attachments (Files / Images / Video)
  │
  ▼
DocumentService / VideoProcessorService / WorkspaceService
  │  Extracts PDF/text, samples CSV (>50 rows), resizes images,
  │  compresses video or extracts keyframes, writes workspace files
  ▼
SQLite (WAL) & ChatNotifier
  │  Persists user message, attaches Context Anchors & /compact checkpoint,
  │  applies per-model ThinkingTransform profile
  ▼
BackgroundLockService (StreamingService.kt)
  │  Starts Android Foreground Service + WakeLock + WifiLock
  ▼
ProviderAdapter (OpenAI / Anthropic / Custom Gateway)
  ├──► SSE chunks (text, thinking, usage & cache telemetry) ──► Live UI
  └──► Tool call? (web_search, web_fetch, code_interpreter, workspace)
         │
         ▼
       Executed locally on Android ──► Result appended ──► Next turn
  │
  ▼
Stream Complete
  └─► Releases temporary service lock, saves tokens/cache & workspace artifacts
```

### Technical Notes

- **Polymorphic cache telemetry**: Normalizes prompt cache metrics across providers (`cache_read_input_tokens` for Anthropic, `prompt_tokens_details.cached_tokens` for OpenAI/gateways, `cachedContentTokenCount` for Gemini, `prompt_cache_hit_tokens` for DeepSeek) into a unified percentage in the HUD and message footer.
- **Alternating roles invariant**: Consecutive tool results from a single turn are grouped into a single `user` message block, and provider adapters scan history backward to pair `tool_use_id`s cleanly with Anthropic's strict `user -> assistant -> user` requirement.
- **Large backup handling**: Exports query raw SQLite maps directly (`getSessionMaps()`, `getAllMessageMaps()`) with compact JSON encoding and run PBKDF2/AES-256-GCM inside `compute()`, avoiding UI freezes and out-of-memory errors on databases exceeding 80 MB.

---

## License

This project is licensed under the [MIT License](LICENSE).
