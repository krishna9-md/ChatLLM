# AGENTS.md - Project Context & Guidelines

## 1. Project Overview
A modern, extensible Android AI Chatbot built with Flutter, featuring client-side agentic capabilities, multi-provider LLM support, multimodal vision, universal document & file ingestion (.md, .pdf, .txt), autonomous dual-engine AI web search (Tavily & Exa AI), real-time quota telemetry, configurable search effort, and automated compilation via GitHub Actions CI/CD.

### Core Objectives
- **Multi-Provider Support**: Seamlessly connect to OpenAI, Anthropic (Claude 3.7 Sonnet), or any custom OpenAI-compatible gateway (e.g., OpenRouter, LiteLLM, Ollama, Groq, local proxy).
- **Client-Side Agentic Loop**: Autonomous function/tool calling loop running inside Flutter (execute tools, send results back, iterative reasoning, multi-turn tool calling).
- **Vision & Multimodal**: Capture or select images with multi-select gallery support (`pickMultiImage`), compress, encode to Base64, and pass directly in the message payload to vision-capable models (OpenAI GPT-4o, Claude 3.5/3.7 Sonnet, etc.). Operates independently of function-calling tools.
- **Universal Document, Code, Media & File Ingestion with Clean UI Attachment Cards**:
  - **Universal Format Ingestion & Decoupled Extraction**: File picker allows attaching any supported file without artificial extension barriers (`FileType.any`):
    - **Source Code & Developer Files** (`.cpp`, `.h`, `.c`, `.hpp`, `.py`, `.dart`, `.rs`, `.go`, `.java`, `.ts`, `.js`, `.json`, `.yaml`, `.sql`, etc.): Full UTF-8 content extraction and presentation in code-friendly cards.
    - **Document Layer** (`.pdf` via `syncfusion_flutter_pdf`, `.md`, `.txt`, `.csv`): High-fidelity text layer extraction.
    - **Multimodal Image Ingestion** (`.png`, `.jpg`, `.jpeg`, `.webp`, `.gif`, `.svg`): Raster images attached via the file picker are automatically registered into the multimodal vision pipeline (`attachedImages`) for vision-capable models, while vector SVGs are extracted as readable XML markup.
    - **Media & Binary Descriptors** (`.mp4`, `.mkv`, `.mp3`, `.wav`, `.zip`, `.tar.gz`, `.bin`): Structured file descriptor cards preserving device path and size without risking SQLite CursorWindow OOM corruption.
  - **Zero Wall-of-Text Pollution**: User prompt view displays only the clean user query preceded by high-contrast file attachment badges with color-coded format icons (`[ 📄 filename.cpp • 14.2 KB • ~3.5k tok ] [👁 preview]`), completely eliminating raw text dumps in the chat history.
  - **Interactive Extracted Text Inspection**: Users can tap `[👁 preview]` on any file card to inspect the full client-side extracted text in a smooth monospace bottom sheet dialog.
  - **Staged File Dock**: Attached files appear as removable chips (`[✕]`) directly above the prompt input bar prior to submission with category-specific icons and colors.
- **Autonomous Dual-Engine AI Web Search (Tavily & Exa AI)**:
  - **Dedicated Premium AI Search Engines**: Purged low-quality generic SERP scrapers (DuckDuckGo / Jina Reader) in favor of specialized AI search APIs:
    - **Tavily Search API**: High-density RAG extraction optimized for agentic LLMs.
    - **Exa AI (Neural Search)**: Semantic neural search with full page content parsing (`https://api.exa.ai/search`).
  - **Configurable Search Effort (Free-Tier Compatible)**:
    - **Standard / Fast Effort**: Tavily `search_depth: "basic"` (1 credit per search), Exa `type: "fast"` with ~1,000 char extraction. Fast, token-efficient, and budget-friendly.
    - **Deep / Comprehensive Effort**: Tavily `search_depth: "advanced"` (2 credits per search), Exa `type: "neural"` with ~2,500 char extraction. Deep, exhaustive research fully supported on free tier.
  - **Live Quota & Limit Telemetry**:
    - **Tavily Live API Endpoint**: Queries official server endpoint `GET https://api.tavily.com/usage` with `Authorization: Bearer <key>` + `"include_usage": true` on search requests. Displays exact server-reported monthly credit usage (e.g. `25 / 1,000 requests`).
    - **Exa AI Quota Tracking**: Because `api.exa.ai` does not expose an open billing endpoint by security design, Exa uses local request count tracking combined with proactive `HTTP 402 (Payment Required)` detection to immediately notify when the Exa balance is exhausted.
    - **Injected Context Token Metric**: Tool execution logs in chat display the exact context token count absorbed into the prompt:
      ```text
      ● tool: web_search [tavily:deep]
        ↳ 5 sources • 1.4k tokens injected
      ```
  - **Autonomous Natural Tool-Calling (OpenCode / KiloCode Pattern)**:
    - **Zero Pre-Fetch Latency**: Purged rigid regex interceptors in favor of native model-driven tool calling. User prompts are sent immediately to the LLM (0 ms delay), allowing everyday chat and coding prompts to stream with zero wait time.
    - **Self-Directed Research**: The model autonomously decides during its thinking phase whether it needs live research. If needed, it emits `tool_calls` (`web_search` or `web_fetch`), which are executed locally via Tavily or Exa AI and fed back into the agent loop.
  - **Full Context Ingestion**: Preserves rich article content from Tavily and Exa without lossy truncation, allowing the LLM access to complete factual research data.
- **Resilient Multi-Turn Protocol & Alternating Roles**:
  - Full backwards scanning in OpenAI and Anthropic adapters ensures multi-tool calls in a single turn are properly paired with corresponding tool responses.
  - Groups multiple consecutive `tool_result` blocks into a single `user` turn in Anthropic Claude, strictly obeying Anthropic's alternating roles invariant (`user -> assistant -> user`) without 400 Bad Request errors.
- **Continuous Background Streaming via Termux-Style Persistent WakeLock, Foreground Service & Runtime Permission**:
  - Eliminates connection hangs, socket resets (`ECONNRESET` / `Broken pipe`), and background drops when the app is minimized during active LLM streaming.
  - **Termux-Style Persistent WakeLock (`[ ⚡ WAKELOCK ]`)**: Provides a user-controlled hardware lock switch in the Tmux Statusline HUD, Drawer, and Settings. Holds CPU (`PARTIAL_WAKE_LOCK`) and high-performance WiFi lock (`WIFI_MODE_FULL_LOW_LATENCY`) indefinitely, ensuring background tasks are 100% immune to the Android Linux cgroup v2 freezer and Doze mode when minimized or screen-locked.
  - **Ongoing Status Bar Notification with Quick Release**: Engages an Android native **Foreground Service (`StreamingService.kt`)** with `ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC`, ongoing notification, and a direct **`[ ⏹ Release WakeLock ]`** action button in the notification drawer.
  - **Android 13+ Runtime Permission (`POST_NOTIFICATIONS`)**: Transparently prompts and handles runtime notification permissions on Android 13/14/15 to prevent OS foreground service termination.
  - **Android Battery Saver Exemption (`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`)**: Provides 1-tap exemption from Android OS Doze mode in Settings (Tools tab) so Android OS never throttles network access to background sockets when minimized.
  - **Self-Healing Stream Auto-Recovery**: If a network handover or temporary socket interruption occurs, automatically re-acquires locks and seamlessly reconnects to the stream (up to 3 retries with exponential backoff) while safeguarding previously streamed partial content so answers never vanish.
  - Configures resilient TCP keep-alive socket parameters (`idleTimeout: Duration(seconds: 180)`, `connectTimeout: 45s`, `receiveTimeout: 10m`) on streaming adapters.
  - **Fault-Tolerant Partial Streaming Persistence**: If a network failure or disconnection persists after retries, any partially received assistant text and thinking traces are safeguarded directly into SQLite with an inline diagnostic tag (`[⚠️ Interrupted during streaming • Partial response preserved]`), eliminating token waste and preventing answers from disappearing.
- **Unified Direct File Export (Storage Access Framework) & Safe Document Sharing**:
  - Solves the Android Share Sheet / ZArchiver dilemma where raw intents forced users to compress files to zip and extract them manually.
  - **Direct Save to Storage (SAF)**: Utilizes native Android Storage Access Framework (`FilePicker.saveFile` via `ACTION_CREATE_DOCUMENT`), allowing users to save `.md` session transcripts and `.json` backup vaults directly into their chosen directory (`Downloads`, `Documents`, SD card) with zero third-party app dependencies.
  - **Safe Document Share Sheet (XFile)**: When sharing via external apps (Telegram, Drive, WhatsApp), writes an actual physical file in temporary storage and shares its content URI (`content://...flutter.share_provider`) instead of dumping massive raw text into Android's 1MB Binder IPC buffer, completely preventing `ChooserActivity` freezes and ANR crashes.
- **Thread-Safe SQLite & Memory Crash Guards**:
  - **Thread-Safe Completer & WAL Mode**: SQLite runs in Write-Ahead Logging (`PRAGMA journal_mode=WAL;`) with `Completer<Database>` gating to eliminate `database locked` race conditions.
  - **Defensive Type Parsing**: Universal numeric and timestamp normalization (`_parseNullableInt`, `_parseNullableDouble`, `_parseDateTime`) in `ChatMessage.fromMap` and `ChatSession.fromMap`, preventing `TypeError` from blocking session loading.
  - **CursorWindow & OOM Guard**: Images are automatically downscaled to max 800x800 (quality 75%) prior to Base64 SQLite storage, safely staying well below Android's 2MB `CursorWindow` limit, and rendered with `cacheWidth/Height: 150` to safeguard device RAM.
  - **SelectableRegion Lifecycle Isolation**: Bound `SelectionArea` and `ListView.builder` to unique session keys, preventing Flutter engine `debugNeedsLayout` assertion crashes upon session switching.
- **Reasoning Token Budget & Output Truncation Guard**:
  - **Expanded Max Output Ceiling**: Configured default `max_output_tokens` to 8,192 / 16,384 tokens to ensure reasoning models (DeepSeek-R1, Claude 3.7 Sonnet) have ample token room for both their thinking phase and the final comprehensive answer.
  - **Length Cut-Off Diagnostic**: Detects when generation terminates with `finish_reason: "length"`. If a model runs out of tokens during reasoning before completing its answer, an informative CLI notice is surfaced in the response footer:
    ```text
    [⚠️ Token output limit reached during reasoning. Increase 'Max Output' in Settings to allow the model to complete its answer.]
    ```
- **Top Tmux Statusline HUD (2-Layer Developer Terminal Architecture)**:
  - Pinned status bar at the top split into two dedicated layers:
    - **Layer 1 (Control & Status)**: Active Persona badge (`[GENERAL ASSISTANT]`), Active Model chip (`[🧠 model-id]`), Web Search Engine indicator (`web: tavily` or `web: exa`), and active mode badges (`[📌 2]`, `[🔬 DEEP]`, `[🛒 SHOP]`).
    - **Layer 2 (Real-Time Telemetry & Context)**: Prominent, unclipped Context Window token meter (`● ctx: 1.2k / 128k • 1%`) and Cache hit rate (`cache: 74%`), preventing text clipping on narrow mobile screens.
  - Tapping chips triggers their respective interactive modal sheets.
- **Strict Alternating Roles Enforcement**:
  - Pre-fetched live research data is merged directly into the user message context (`[LIVE RESEARCH CONTEXT]...[END RESEARCH CONTEXT]`), strictly obeying Anthropic Claude's `user -> assistant -> user` requirement.
  - Skips redundant `tools` schema declarations when research context is already attached, preventing recursive tool-calling loops, multi-turn crashes, and empty stream terminations.
- **Guaranteed Token & Polymorphic Prompt Cache Telemetry**:
  - Captures input, output, and total tokens from SSE streams (`stream_options` on OpenAI / `message_delta` on Anthropic).
  - **Universal Multi-Engine Prompt Caching**:
    - **OpenAI & Gateways**: Injects `stream_options: {"include_usage": true}` across all custom gateways with automatic fallback for legacy proxies.
    - **Anthropic Claude**: Explicitly primes prompt caching via `'anthropic-beta': 'prompt-caching-2024-07-31'` and structured system prompt ephemeral breakpoints (`"cache_control": {"type": "ephemeral"}`).
    - **Polymorphic Telemetry Extraction**: Detects and extracts cache hit tokens across Google Gemini (`cached_content_token_count`), DeepSeek (`prompt_cache_hit_tokens`), Anthropic (`cache_read_input_tokens`), and OpenAI/OpenRouter (`prompt_tokens_details.cached_tokens`).
    - **Session Persistence**: Restores exact cache hit rate and token metrics from SQLite upon switching sessions or reopening the app.
  - Falls back to character-ratio heuristics if the server stream omits usage metadata, ensuring every response always displays its token telemetry footer.
- **Inline LaTeX & Technical Math Symbol Preprocessor**:
  - Automatically translates raw inline LaTeX math notation emitted by LLMs into clean Unicode terminal glyphs (`\rightarrow` / `\to` → `→`, `\text{...}` → clean text, `^2` → `²`, `$V_{OL}$` → `V_OL`, `\Omega` → `Ω`, `\mu` → `µ`, `\approx` → `≈`) while strictly preserving code blocks.
- **Session Workspace & Targeted Patching (`edit_file` / Aider & Claude Code Paradigm)**:
  - Each chat room owns an isolated, persistent local storage directory on the device: `app_flutter/workspaces/{sessionId}/`.
  - **Zero Context Bloat (Detached File Ingestion)**:
    - Attached markdown (`.md`), script, and document files are saved physically to the session workspace directory instead of being dumped raw into SQLite chat history.
    - User message payload includes an ultra-compact descriptor badge (`[ 📁 laporan.md • 14.2 KB • ~350 lines ]`), eliminating 90%–99% context token consumption while remaining fully inspectable in the monospace preview bottom sheet.
  - **Autonomous Model-Driven Workspace Tools (No Hardcoded Regex)**:
    - `list_workspace_files()`: inspects filenames, formatted sizes, and line counts.
    - `read_file(path, offset, limit)`: reads entire file or targeted line slices on-demand (e.g. reading full whitepapers or specific chapters).
    - `search_file(query, path)`: fast local keyword and phrase search returning line numbers and matching text without regex prompt interceptors.
    - `edit_file(path, old_string, new_string, replace_all)`: targeted exact string replacement (Aider / Claude Code pattern). Allows updating existing components (e.g. adding a reset button or fixing a bug) in milliseconds without rewriting entire 400+ line files from scratch, slashing output token consumption from 3,000+ tokens to ~80 tokens.
    - `write_file(path, content)`: creates new documents, scripts, and applications in the session directory.
  - **Auto-Saved Artifacts**: Generated `<antArtifact title="App.jsx">` and syntax code blocks (`markdown:doc.md`, `jsx:App.jsx`) are automatically written to the active workspace on streaming completion.
  - **Top HUD & AppBar Session File Explorer (`[ 📁 X files ]`)**:
    - Live workspace file count badge pinned in both the Tmux Statusline HUD Layer 1 and AppBar actions.
    - Tapping opens the interactive **Session File Explorer**: file search filter, `[👁 view]` monospace viewer with copy, `[⚡ run]` instant Live Preview sandbox launcher (for HTML/React/SVG), `[💾 save]` native export via SAF, `[🗑 delete]` with confirmation, and `[+] Import` device file picker.
  - **Atomic Lifecycle & Encrypted Backup Integration**:
    - When a session is forked, its workspace files are duplicated to the new branch.
    - When a session is deleted, its workspace directory is wiped cleanly.
    - Workspace files are included in `.chatllm` backup archives (encrypted with AES-256-GCM when master password is used) and restored automatically.
- **Strict Terminal CLI Theme Consistency**:
  - Custom markdown stylesheet with terminal dark blockquotes (`_CliColors.surfaceElevated` with green indicator border), eliminating default Flutter pastel blue backgrounds (`Colors.blue.shade100`), unstyled tables, and raw links.
- **Autonomous Session Compaction (`/compact`)**:
  - High-density single-turn technical distillation that condenses lengthy conversations (e.g., 40k+ tokens down to ~1.2k tokens, a 97% reduction) while preserving crucial architecture decisions, component values, schematic logic, and pending next steps.
  - **In-Place Checkpoint Boundary**: Keeps the entire previous chat history accessible for scrolling in SQLite, while isolating the API payload to the checkpoint summary + new messages, resetting the Tmux HUD context counter (`ctx: 1.2k/200k • 1%`) and preventing attention degradation.
  - Interactive terminal checkpoint banner (`─── [ SESSION COMPACTED • 40.4k → 1.2k tok (-97%) ] ───`) with one-click full distilled summary inspection.
- **Live Interactive Artifacts Sandbox (React 18 + Tailwind CSS + Lucide Icons + Chart.js Canvas)**:
  - Detects code blocks formatted as interactive artifacts (`html`, `htm`, `svg`, `jsx`, `tsx`, `react`, `xml` with `<svg`, or documents starting with `<!DOCTYPE html>`).
  - Embeds an instant `[ ⚡ Live Preview ]` launcher directly inside the terminal code block header.
  - Launches an isolated, responsive bottom-sheet sandbox powered by `webview_flutter` running 100% offline with zero external server dependencies. Features:
    - **In-Browser JSX/TSX Transpilation**: Powered by Babel Standalone, auto-mounting React 18 components with Hooks (`useState`, `useEffect`, etc.).
    - **Tailwind CSS & Lucide Icons**: Instant modern utility styling and crisp vector icons.
    - **Interactive Chart.js Canvas**: Hardware-accelerated interactive charts with touch tooltips and zooming.
    - Full vertical/horizontal touch scrolling via `EagerGestureRecognizer`, native zoom controls, external link opening via `url_launcher`, real-time JavaScript console interception (`ChatLLMConsole` logging `console.log`, `console.warn`, `console.error`), reload button, one-click code copy, and direct device file export via SAF (`FilePicker.saveFile` to `.html` or `.svg`).
- **Client-Side Headless JavaScript Code Interpreter (`code_interpreter`)**:
  - Sandboxed execution of JavaScript code in a headless WebView runtime on the user device.
  - Eliminates LLM math/number hallucinations for financial simulations, compound interest, loan amortizations, statistics, and sorting.
  - Native helper functions `getAttachedFile(name)` and `parseCsv(text)` allow querying and aggregating attached CSV datasets in milliseconds without transmitting large data dumps to LLM APIs.
  - Protected with a 7-second watchdog execution timeout against infinite loops.
- **Smart Adaptive CSV & TSV Ingestion (95%+ Token Reduction)**:
  - Eliminates massive context token consumption from attached tabular datasets:
    - Files with ≤ 50 rows are delivered in full.
    - Files with > 50 rows are adaptively sampled into **Metadata & Column Types + Head (5 rows) + Tail (2 rows)**, dropping context consumption from 80k+ tokens to ~350 tokens (99% reduction).
    - Unabridged raw content is stored in fast device memory cache (`DocumentService.activeAttachedFiles`) accessible on-demand by `code_interpreter`.
    - Attachment preview sheet displays adaptive sampling status with one-click `[ Full Raw CSV ]` inspection toggle.
- **Claude-Style Model File Generation & Direct Document Export (`[ 💾 Save .md ]`)**:
  - When the model is asked to generate standalone markdown documents, reports, or code files (e.g., "buatkan file .md"), it wraps the output in code blocks with suggested filenames (`markdown:laporan.md` or `python:script.py`).
  - Terminal code block headers detect markdown and code documents, automatically rendering a dedicated `[ 💾 Save .md ]` or `[ 💾 Save .<ext> ]` button directly beside `[⎘ copy]`.
  - Directly launches Android Storage Access Framework (`FilePicker.saveFile`), saving `.md`, `.txt`, or code files straight to device storage (`Downloads`, `Documents`, SD card) with zero manual copy-pasting.
- **Full-Capacity Document & Markdown Ingestion (Zero Unnecessary Truncation)**:
  - Removed arbitrary 100k character cutoffs in `DocumentService.processFile`, elevating the ingestion ceiling to 1,000,000 characters (~1MB UTF-8 text / ~250k tokens).
  - Enables full, untruncated delivery of complex technical whitepapers, architectural specs, and multi-file code dumps to modern large-context models (Claude 3.7 Sonnet 200k, Gemini 1M+, GPT-4o 128k).
  - Implements a defensive 1M-character cap to ensure database rows never breach Android's native 2MB SQLite `CursorWindow` limit.
- **Session Forking & Conversation Branching (`forkSession`)**:
  - Enables non-destructive conversation branching to test alternative prompts, explore side topics, or run different architectures without polluting the original chat history.
  - **Full Session Fork**: Accessible via the AppBar branching icon (`Icons.call_split_rounded`) and Drawer session items, cloning the entire conversation into a new `"[Fork] ..."` session.
  - **Turn-Specific Branching ("Fork from here")**: Accessible via user message context menu (long-press) and assistant response telemetry footer (`[fork]`), cloning the conversation history *only up to that specific turn*.
  - **Transactional Integrity**: Clones records atomically in SQLite (`db.transaction`), assigning fresh UUIDs, maintaining token metrics, thinking traces, and context anchors.
- **Context Anchors ("Never-Forget" Permanent Memory)**:
  - Users can pin critical directives, system constraints, pinout specs, or architecture invariants directly to **Context Anchors** (`[ 📌 Pin to Context Anchor ]`) via long-press menus and message action footers.
  - Anchored messages receive a distinct high-visibility badge (`[ 📌 CONTEXT ANCHOR • NEVER FORGET ]`) and an active indicator in the top Tmux HUD (`📌 2`).
  - Injected deterministically into the LLM system prompt layer with ephemeral prompt cache priority, ensuring core constraints are 100% immune to session sliding, `/compact` distillation, or conversation truncation.
- **Client-Side Autonomous Deep Research Mode**:
  - Activated on-demand via the prompt input toggle `[🔬 DEEP RES]` or by prefixing prompts with `/deep <query>`.
  - Implements an autonomous 4-phase investigative research loop:
    1. *Phase 1 (Deconstruction)*: Breaks down complex inquiries into multi-vector search queries.
    2. *Phase 2 (Multi-Query Crawl)*: Autonomously executes sequential `web_search` and `web_fetch` calls across primary technical documentation and benchmark sources.
    3. *Phase 3 (Fact Cross-Validation)*: Reconciles contradictory claims and validates numerical metrics across at least 3 distinct sources.
    4. *Phase 4 (Synthesis)*: Compiles an exhaustive technical report (1,500–3,000 words) featuring an Executive Abstract, Architecture Analysis, Comparative Matrix, Practical Caveats, and a Verified Bibliography with direct Markdown links.
  - Emits real-time terminal progress telemetry in the status bar while holding an Android Partial WakeLock to guarantee uninterrupted background research.
- **Client-Side Autonomous Shopping & Marketplace Intelligence (`/shop`)**:
  - Activated on-demand via the prompt input toggle `[🛒 SHOP]`, attachment sheet action, or prefixing prompts with `/shop <item> [budget / criteria]`.
  - Implements an autonomous 4-phase e-commerce research & anti-fraud verification loop:
    1. *Phase 1 (Parameter & Variant Extraction)*: Parses product target, variant options, user budget constraints, mandatory specifications, and strictly separates primary device from accessories/spares.
    2. *Phase 2 (Multi-Vector Marketplace Crawl & Title Scrutiny)*: Autonomously queries online marketplaces (Tokopedia, Shopee, Blibli, Amazon, Bukalapak) and aggregators (Pricebook, iPrice) for live pricing and listing states, strictly scrutinizing titles to prevent confusing accessories/cables with core devices.
    3. *Phase 3 (Fraud, Anomaly & Anti-Similarity Identity Audit)*:
       - Strict exact-match verification: Never claims a store sells the target product if the store only sells related or similar items.
       - Flags suspicious listings priced >30–50% below prevailing market value with `[⚠️ Warning: Harga Anomali / Potensi Barang Tiruan atau Refurbished]` or identifies them as accessories (`[⚠️ Bukan Unit Utama • Hanya Aksesori/Part Pengganti]`).
       - Differentiates seller tiers (Official Store / Authorized Reseller vs Star/Power Merchant vs Unverified Regular Sellers).
       - Extracts buyer sentiment and defects from 1–3 star user reviews (battery degradation, fragile build, counterfeit complaints).
       - Honest Non-Existence Protocol: If not listed or out of stock locally, explicitly states `[❌ Produk Spesifik Tidak Ditemukan di Marketplace Lokal]` instead of fabricating listings or prices.
    4. *Phase 4 (Dual-Output Synthesis)*: Generates a monospace comparison table in markdown with 🏆 Best Value and 🚀 Top Performer picks (or verified DIY/import alternatives if unlisted), alongside an embedded interactive HTML/CSS/JS comparison widget viewable offline via `[ ⚡ Live Preview ]` in ChatLLM's sandbox.
- **Interactive Evidence & Citation Inspector**:
  - In response turns using web research (`web_search` or `web_fetch`), users can inspect raw extracted sources via the `[ 🔍 Inspect Evidence ]` action.
  - Launches a monospace inspector dialog detailing source domain badges (`github.com`, `docs.anthropic.com`), direct URLs, verified raw quote snippets, and calculated token footprints.
  - Includes a real-time keyword search filter and one-click quote copy, providing 100% transparency into the data ingested by the LLM.
- **Offline Mermaid.js Diagram & Flowchart Visualizer**:
  - Detects code blocks formatted with Mermaid syntax (`mermaid`, `graph`, `flowchart`, `sequenceDiagram`, `classDiagram`, `stateDiagram`, `erDiagram`, `gantt`, `gitGraph`, `mindmap`).
  - Embeds an instant `[ 📊 View Diagram ]` launcher in the terminal code header bar.
  - Renders interactive vector diagrams inside an isolated WebView with full dark terminal styling (#0F1117 background, #22C55E lines, #161922 nodes), touch pinch-to-zoom, pan, reload, and direct device file export via SAF (`FilePicker.saveFile` to `.mmd` or `.svg`).
- **Interactive Slash Command Palette (`/` Quick Action Dock)**:
  - Typing `/` in the prompt input dock instantly summons a sleek floating terminal command popover directly above the keyboard.
  - Provides instant access to `/deep` (investigative whitepaper), `/shop` (marketplace price & fraud audit), `/compact` (session distillation), `/clear` (fresh session), and `/help` (command cheat sheet).
  - Tapping inserts the template parameter with automatic cursor positioning or triggers the operation directly.
- **Session Deletion Confirmation Dialog**:
  - Protects users from accidental session loss by requiring explicit confirmation in a styled terminal modal dialog before deleting any chat room.
- **Clean Provider Reasoning Configuration**:
  - Replaces verbose, transient model identifier names in Settings with elegant provider family categorizations (Anthropic, OpenAI, DeepSeek, Custom Gateways).
- **Unbounded Autonomous Tool Calling (No Iteration Barrier)**:
  - Eliminated the arbitrary 5-iteration cap on the client-side agent loop, allowing LLMs to autonomously execute as many tool calls (`web_search`, `web_fetch`) as needed to resolve complex research or shopping queries.
  - Safely protected with responsive user stop/abort (`CancelToken`) and Android Partial WakeLock to ensure uninterrupted execution without battery drain after completion.
- **Stop / Abort Generation**: Instant abort button during streaming or tool loop execution using Dio `CancelToken`, safely preserving partial responses in SQLite without crash.
- **Tactile Haptic Feedback**: Micro-haptic tactile pulses (`HapticFeedback`) upon message send, tool execution, copy, and abort actions.
- **Session Export to Markdown**: Export entire chat sessions (prompts, assistant outputs, thinking traces, cited sources, and telemetry) to `.md` via Android share sheet.
- **Extended Thinking & Reasoning Accordion**: Support for deep thinking models (Claude 3.7 Sonnet, DeepSeek R1, OpenAI o1/o3) with interactive collapsible thinking blocks and token effort controls (`low` to `xhigh`).
- **Local Encrypted Vault Backup & Restore (Zero-Account & Privacy-First)**:
  - Complete local backup and restore of all multi-session chat rooms, messages, token telemetry, and settings into portable `.chatllm` / `.json` files.
  - **Encrypted Vault Architecture**: Sensitive API keys (OpenAI, Anthropic, Tavily, Exa) can optionally be included in the backup by locking the archive with an **AES-256-GCM** vault encrypted using a user-specified Master Password (PBKDF2/SHA-256 key derivation with random salt).
  - **Sanitized Backup (Default)**: Without a master password, the backup exports pure chat history, telemetry, and non-sensitive preferences while stripping API keys.
  - **Atomic Transactional Restore**: Supports *Merge / Append* (combines sessions with existing history) or *Replace All* modes within an SQLite transaction (`db.transaction`), ensuring atomic rollbacks if corrupted data is encountered.
- **Resilient Key Storage**: Double-layer encrypted storage using `flutter_secure_storage` (v10 with cipher auto-migration) paired with a local backup layer to guarantee API keys survive APK updates without triggering 401 errors.
- **CI/CD Build Pipeline**: All builds and compilation (APK/AAB/Release) are handled automatically via GitHub Actions upon git push/tag.

---

## 2. Tech Stack & Dependencies

| Category | Technology / Package | Purpose |
|---|---|---|
| **Framework** | Flutter (Dart 3.x) | Android native compilation |
| **State Management** | `flutter_riverpod` | Reactive, decoupled state and dependency injection |
| **Networking & SSE** | `dio` | HTTP requests, Server-Sent Events (SSE) streaming, `CancelToken` abort |
| **Secure Storage** | `flutter_secure_storage: ^10.3.3` | Encrypted storage for API keys (Android Keystore) with cipher auto-migration |
| **Local Database** | `sqflite`, `shared_preferences` | Persistent multi-session chat rooms, message history, token telemetry, quota counters & fallback config |
| **Cryptography & Vault** | `encrypt`, `crypto` | AES-256-GCM vault encryption, PBKDF2/SHA-256 key derivation & integrity verification |
| **Media & Vision** | `image_picker` | Multi-image selection (`pickMultiImage`) and camera capture |
| **File & Document Ingestion** | `file_picker`, `syncfusion_flutter_pdf` | Attachment of `.md`, `.txt`, `.pdf` and client-side text extraction |
| **Session Export** | `share_plus` | Native Android share sheet integration for `.md` session exports |
| **HTML & Web Scraping** | Tavily Search (`api.tavily.com`), Exa AI (`api.exa.ai`) | High-density RAG extraction, semantic neural search, live usage telemetry, and direct page text parsing |
| **Markdown Rendering** | `flutter_markdown` | Streaming Markdown, syntax styling, and terminal code blocks |
| **Interactive Sandbox** | `webview_flutter: ^4.14.1` | Offline interactive Artifacts execution sandbox for HTML, CSS, JavaScript & SVG |
| **Link Launching** | `url_launcher: ^6.3.3` | External browser navigation (Chrome) for AI markdown links, sources & artifacts |

---

## 3. Architecture & Key Modules

```text
lib/
├── core/
│   ├── constants/           # Endpoints, default models, limits, storage keys
│   ├── database/            # SQLite DatabaseService (sessions, messages & telemetry CRUD)
│   ├── security/            # Secure key storage & settings preferences
│   ├── services/            # DocumentService (client-side PDF/text extraction)
│   └── errors/              # Custom exceptions & failure handlers
├── features/
│   ├── agents/              # Agent presets (Coding, Research, Translator, etc.)
│   ├── chat/                # Chat screens, message streams, thinking blocks, HUD state
│   ├── providers/           # Provider adapters (OpenAI, Anthropic, Custom Gateway)
│   ├── tools/               # Client-side agent tools (WebFetch, WebSearch [Tavily/Exa], Vision)
│   └── settings/            # Categorized Settings (Providers, Reasoning, Tools, Personas)
└── main.dart
```

### Document & File Ingestion Workflow
1. **Universal Selection & Category-Aware Extraction**:
   - User attaches files via universal picker (`FileType.any` with multi-select).
   - Category-specific processing via `DocumentService`:
     - **Code & Developer Files** (`.cpp`, `.h`, `.py`, `.dart`, etc.): Direct UTF-8 plain text extraction.
     - **PDF Documents** (`.pdf`): High-fidelity text layer extraction via `syncfusion_flutter_pdf`.
     - **Multimodal Images** (`.png`, `.jpg`, `.webp`, `.gif`): Staged into `attachedImages` for vision-capable models (OpenAI GPT-4o, Claude Sonnet), while SVGs are ingested as readable vector XML.
     - **Media & Binaries** (`.mp4`, `.mp3`, `.zip`, `.bin`): Structured device descriptors preventing CursorWindow bloat.
2. **Deterministic Payload Delimitation**:
   - Extraction payload formatted with structured delimiters:
     ```markdown
     [ATTACHED FILE: filename.cpp • 14.2 KB]
     <extracted content>
     [END ATTACHED FILE]
     ```
   - Saved directly to SQLite in the user message `content` to maintain 100% backward compatibility and guarantee full context delivery to all LLM providers.
3. **Smart View Decoupling & Interactive Inspection**:
   - When rendering `_CliUserMessage`, a smart delimiter parser extracts the attachment metadata block and separates it from the pure user prompt query text.
   - The UI isolates files into dedicated `_TerminalFileAttachmentCard` chips with format-specific icons and colors (Cyan for code, Amber for PDF, Pink for images, Purple for video, Orange for audio, Slate for binaries).
   - Tapping `[👁 preview]` opens an interactive monospace bottom sheet displaying the extracted text, preventing chat screen clutter while preserving total transparency.

### Autonomous Dual-Engine Web Search & Scraping Workflow
1. **User Prompt Inspection & Natural Query Routing**:
   - If the user provides a URL (e.g. `https://anthropic.com` or `github.com/...`), it is normalized and routed to `WebFetchTool`.
   - If the prompt is a natural information-seeking inquiry (e.g. *"apa yang kamu tahu soal claude 3.7"*, *"siapa pendiri deepseek"*, *"info rilis terbaru"*, etc.), it is recognized and routed automatically to `WebSearchTool`.
   - Casual chit-chat, creative tasks, and standard programming prompts bypass web search for instant response.
2. **Dual-Engine Search Selector & Effort Mode**:
   - **Tavily Search API** (`https://api.tavily.com/search`):
     - `basic` effort: 1 credit per query, rapid RAG snippet extraction.
     - `advanced` effort: 2 credits per query, deep exhaustive scraping across multiple ranked domains.
     - Live usage tracking via `GET https://api.tavily.com/usage`.
   - **Exa AI Neural Search** (`https://api.exa.ai/search`):
     - `fast` effort: Quick neural/hybrid lookup with ~1,000 char extraction per page.
     - `neural` effort: Deep semantic embedding match with ~2,500 char extraction per page (`numResults: 5, contents: { text: true }`).
     - Local request counter with 402 payment required detection.
   - If one engine is missing its key or fails, the user is informed clearly on the statusline without silent falling back to subpar SERP scrapers.
3. **Context Merging & Role Alternation**:
   - The fetched data is saved as a discrete terminal tool event for UI visibility (`● tool: web_search [tavily:deep] • 1.4k tokens injected`).
   - When preparing messages for LLM adapters, research context is merged directly into the user message body:
     ```text
     <user prompt>

     [LIVE RESEARCH CONTEXT]
     <ranked search snippets or neural page text>
     [END RESEARCH CONTEXT]
     Please provide a comprehensive, direct, and well-structured answer to the user prompt above using the live research context and your knowledge base. Cite relevant sources with accurate links where appropriate. Do not output planning or search intentions—provide the actual answer directly to the user.
     ```
   - This ensures strict alternation of `user` and `assistant` roles required by Anthropic Claude and OpenAI-compatible gateways.
4. **Synthesis without Recursive Loop**:
   - Redundant tool schemas are omitted during synthesis turns, preventing the model from re-calling tools and ensuring direct, high-quality answers. Thinking traces are cleanly isolated within the collapsible accordion and not duplicated in the markdown body.

### Local Encrypted Vault Backup & Restore Workflow
1. **Memory-Efficient Data Package Aggregation**:
   - Queries raw maps directly from SQLite (`getSessionMaps()`, `getAllMessageMaps()`) bypassing intermediate Dart model object instantiation to save over 50% RAM.
   - Serializes using compact `jsonEncode` (eliminating bloated `JsonEncoder.withIndent` whitespace expansion) preventing OOM crashes on massive 80MB+ databases.
2. **Encrypted Vault Mode (Optional Master Password) & Background Isolate Compute**:
   - Offloads **PBKDF2 with SHA-256** key derivation and **AES-256** encryption/decryption to a background `Isolate` via `compute()`.
   - Prevents Android ANR and UI thread lockup, keeping UI spinners animating at a smooth 60 FPS.
   - When the user opts to include sensitive API keys (OpenAI, Anthropic, Tavily, Exa):
     - Derives a 256-bit encryption key using PBKDF2 with SHA-256 (10,000 iterations + cryptographically secure 16-byte random salt).
     - Encrypts the payload using AES-256 with a unique 16-byte initialization vector (IV) and HMAC-SHA256 authentication tag.
     - Produces a secure portable container (`"version": 1, "encrypted": true`).
   - **Sanitized Mode (Default / No Password)**:
     - Excludes all API keys from the export, producing a clean JSON (`"encrypted": false`) that can be safely shared or backed up without credential exposure.
3. **High-Throughput Batched Transactional Restore (`txn.batch`) & Terminal Progress Animation**:
   - Displays an uncancelable terminal progress dialog (`_showTerminalProgressDialog`) with animated spinner during archive inspection, export, and restore phases.
   - Executes SQLite database restoration in 500-item chunks using `txn.batch()` with `noResult: true`. Reduces multi-thousand row inserts from 10–15 seconds of blocking I/O down to milliseconds without UI freezing.
   - Supports **Merge / Append** and **Replace All** modes with atomic rollback protection.

### Universal Multi-Engine Prompt Caching & Telemetry Workflow
1. **Request-Side Stream Configuration & Session Affinity**:
   - **Session Affinity Headers & Continuity**: Propagates persistent session identifiers (`X-Session-Id`, `session-id`, `x-session-id`, `x-session-affinity`) alongside payload parameters (`session_id`, `prompt_cache_key`, `conversation_id`, `user: user_<id>`) on OpenAI-compatible gateways (9Router, OpenRouter, LiteLLM), and `metadata: { user_id: '_session_<id>' }` plus `x-claude-code-session-id` on Anthropic. This enables router-level session continuity and deterministic conversation ID derivation for Google Antigravity and Claude caching.
   - **OpenAI & Custom Router Gateway**: Automatically injects `'stream_options': {'include_usage': true}` into every streaming request payload, accompanied by `'cache_control': {'type': 'ephemeral'}` on system prompts to prime OpenRouter, 9Router, and LiteLLM caching. Includes dynamic resilient fallback that retries without `stream_options` if an older local proxy returns 400.
   - **Direct Anthropic SDK**: Sends header `'anthropic-beta': 'prompt-caching-2024-07-31'` and structures the `system` parameter with ephemeral cache breakpoints (`"cache_control": {"type": "ephemeral"}`).
2. **Polymorphic Telemetry Extraction**:
   - Analyzes streaming usage payload to detect engine-specific cached token representations across diverse gateways:
     - OpenAI standard / Gemini via OpenAI SDK / 9Router / LiteLLM: `usage['prompt_tokens_details']['cached_tokens']` or nested `cache_read_input_tokens` / `cache_read_tokens`.
     - Google Gemini native / Vertex (camelCase & snake_case): `usage['cachedContentTokenCount']` / `usage['cached_content_token_count']` with `promptTokenCount` fallback.
     - DeepSeek API: `usage['prompt_cache_hit_tokens']`.
     - Root-level proxy fields (LiteLLM, vLLM, Ollama, Groq): `usage['cached_tokens']`, `usage['prompt_cache_tokens']`, `usage['cache_read_input_tokens']`.
   - Computes real-time Cache Hit Rate: `(cachedTokens / effectivePromptTokens) * 100` (capped at 100%).
3. **Session State Persistence & HUD Restoration**:
   - Persists `cachedTokens` and `cacheHitRate` into SQLite with each assistant response.
   - Automatically restores the latest cache hit rate and token counts upon switching chat sessions or relaunching the application.

### Inline LaTeX & Technical Math Symbol Preprocessor Workflow
1. **Targeted Code-Block Isolation**:
   - Scans text for fenced (```...```) and inline (`...`) code blocks, preserving code contents untouched.
2. **Display & Inline Math Block Normalization**:
   - Converts display math wrappers (`\[ ... \]` and `$$ ... $$`) into formatted line-separated math.
   - Normalizes inline math blocks (`\( ... \)` and `$...$`).
3. **Symbol, Operator & Structure Translation**:
   - Converts LaTeX arrows: `\rightarrow`, `\to`, `\longrightarrow` → `→`, `\leftarrow` → `←`, `\Rightarrow` → `⇒`, `\updownarrow`, `\mapsto`, etc.
   - Sizing & delimiters: `\left(`, `\right)` → `(`, `)`, `\langle`/`\rangle` → `⟨`/`⟩`, `\vert` → `|`.
   - Fractions & roots: `\frac{a}{b}` → `a/b` or `(a)/(b)`, `\sqrt{x}` → `√(x)`, `\sqrt[3]{x}` → `∛(x)`.
   - Strips formatting wrappers: `\text{...}`, `\mathrm{...}`, `\mathbf{...}` → clean text.
   - Replaces Greek letters (both uppercase and lowercase) with macro whitespace consumption: `\Omega` → `Ω`, `\mu` → `µ`, `\pi` → `π`, `\tau` → `τ`, `\Delta` → `Δ`, etc.
   - Mathematical functions: `\sin`, `\cos`, `\ln`, `\log`, `\lim`, `\det`, `\exp` → clean function names.
   - Operators & relations: `\approx` → `≈`, `\equiv` → `≡`, `\neq` → `≠`, `\le` → `≤`, `\ge` → `≥`, `\times` → `×`, `\cdot` → `·`, `\parallel` → `∥`, `\perp` → `⟂`.
   - Calculus & sets: `\int` → `∫`, `\sum` → `∑`, `\prod` → `∏`, `\infty` → `∞`, `\in` → `∈`, `\forall` → `∀`, `\exists` → `∃`, `\cup` → `∪`, `\cap` → `∩`.
   - Normalizes superscripts (`^2` → `²`, `^3` → `³`, `^n` → `ⁿ`, `^{...}`), cleans subscripts (`_{...}` → `_...`), and strips inline single-dollar math wrappers (`$...$`).

---

## 4. UI/UX Design System: Flat Developer CLI Aesthetic (Aider & Claude Code Style)

The user interface follows a clean, disciplined **Aider / Claude Code Flat Terminal** aesthetic. It eliminates garish neon glows, excessive ASCII borders, and speech bubbles in favor of a true developer CLI atmosphere.

### Color Palette & Authentic Developer CLI Themes
The UI supports 8 authentic developer terminal palettes switchable dynamically via `/theme` or in Settings:
- **Default Flat**: Deep neutral charcoal (`#0F1117`), dark slate surface (`#161922`), terminal green (`#22C55E`).
- **Dracula**: Classic vampire palette (`#282A36`), dark violet surface (`#21222C`), Dracula green (`#50FA7B`), purple (`#BD93F9`), pink (`#FF79C6`).
- **Nord**: Arctic polar night (`#2E3440`), slate surface (`#3B4252`), frost cyan (`#88C0D0`), aurora green (`#A3BE8C`).
- **Monokai**: High-contrast warm charcoal (`#272822`), olive surface (`#1E1F1C`), neon green (`#A6E22E`), yellow (`#E6DB74`), magenta (`#F92672`).
- **Solarized Dark**: Precision teal-dark (`#002B36`), deep base (`#073642`), cyan (`#2AA198`), green (`#859900`), yellow (`#B58900`).
- **Cyber Neon**: Deep obsidian void (`#09090F`), cyber surface (`#12121E`), ultra neon green (`#00FF66`), hot pink (`#FF007F`), cyan (`#00F0FF`).
- **Gruvbox**: Retro warm vintage (`#282828`), earthy surface (`#1D2021`), warm green (`#B8BB26`), yellow (`#FABD2F`).
- **Catppuccin**: Soothing pastel mocha (`#1E1E2E`), mantle (`#181825`), mocha green (`#A6E3A1`), sky (`#89DCEB`), mauve (`#CBA6F7`).

### Core UI Components
1. **Tmux Statusline HUD with Active Search Badge (Pinned at Top)**:
   - Compact top statusbar displaying:
     - Active Persona badge (`[GENERAL ASSISTANT]`).
     - Active Search Engine indicator (`web: tavily` or `web: exa`, with `(set key)` warning if unconfigured).
     - Context token budget (`ctx: 1.2k/128k • 1%`).
     - Cache hit rate (`cache: 74%`).
   - Tapping opens the interactive Agent Persona & Search Engine selector sheet.
2. **Flat Terminal User Prompt with File Attachment Cards & Quick Actions**:
   - If files are attached, displays sleek terminal file cards before the prompt line:
     ```text
     [ 📄 laporan.pdf • 1.4 MB • ~4.2k tok ] [👁 preview]
     > apa yang kamu tahu soal isi dokumen ini        10:45 [⎘] [✎]
     ```
   - **Terminal File Attachment Cards (`_TerminalFileAttachmentCard`)**:
     - Color-coded icons by extension: Amber for `.pdf`, Cyan for `.md`, Terminal Green for `.txt`.
     - File metadata: filename, formatted file size, and approximate injected token footprint.
     - Tap `[👁 preview]` opens monospace text inspection bottom sheet dialog.
   - **Quick Actions Toolbar**:
     - `[⎘ copy]`: Copies prompt text to clipboard with micro-haptic and visual checkmark feedback.
     - `[✎ reuse / edit]`: Injects prompt text back into the bottom input dock for rapid query modification.
     - **Long-Press Action Sheet**: Context menu offering *Copy Prompt*, *Edit in Input Dock*, and *Delete Turn*.
3. **Global Terminal Text Selection (`SelectionArea`)**:
   - Native cross-message selection wrapping both user prompts and markdown responses.
   - Disciplined monospace terminal selection color (`#3322C55E` semi-transparent terminal green) replacing default mobile pastel blue blocks.
4. **Structured Claude Code-Style Tool Call Cards**:
   - Replaces raw `tool: call_...` dumps with authentic Claude Code terminal cards (`CliToolMessage`):
     - **Header & Status**: Tool badge (`code_interpreter`, `web_search`, `web_fetch`) with color-coded icons, execution status (`Running...` with breathing dot, `Completed`, `Failed`), and `[ 🔍 Evidence ]` inspector.
     - **Natural Intent Line**: Displays human-readable intent explaining why the tool was called (`↳ Intent: <explanation>`).
     - **Collapsible Command (Input) Box**: Syntax-badged container (`javascript`, `search`, `url`, `json`) displaying exact executed script/query with direct one-click `[⎘ copy]`.
     - **Collapsible Output (Result) Box**: Monospace output container with separate console logs and return values with one-click `[⎘ copy]`.
     - **Structured Markdown Export**: Exports sessions with dedicated `### 🛠️ Tool: <name>`, `**Command (Input):**`, and `**Output:**` blocks.
5. **Flat Assistant Markdown Stream & Terminal Code Block Boxes**:
   - Markdown streams directly on the terminal background without artificial borders or speech bubbles.
   - **Terminal Code Block Containers (`_TerminalCodeBlockWidget`)**: Fenced codeblocks are encapsulated in dark terminal panels (`_CliColors.surface`, `#161922`) with an integrated header bar (`_CliColors.surfaceElevated`, `#1E2230`).
   - **Direct One-Click Copy (`_TerminalCodeCopyButton`)**: Every code block box displays its detected language on the left (`html`, `css`, `dart`, `cpp`, `python`, `json`, `bash`, etc.) and an instant copy button (`[⎘ copy]`) on the right. Tapping triggers haptic feedback and morphs the button into `[✓ copied!]` in terminal green for 1.5s, eliminating tedious manual text dragging.
6. **Interactive Thought Process Accordion**:
   - Collapsible thinking trace with `▶ Thought process (tap to expand)` and one-click trace copy.
   - Smooth height transition (`Curves.easeInOutCubic`) on expand/collapse.
7. **Assistant Actions: Retry / Regenerate & Copy**:
   - Response footer equipped with dual terminal utility buttons:
     ```text
     Tokens: 520 in (cache: 384 • 74%) • 140 out • 660 total   [↺ retry] [⎘ copy]
     ```
   - **`[↺ retry]` Action**: Automatically rolls back the assistant response (and associated tool traces) in SQLite and resends the user prompt to the active provider.
   - **Dedicated Error Banner Retry**: Displays inline `[ ↺ Retry Request ]` button upon connection timeouts, rate limits, or network failures.
   - **Icon Morphing Visual Feedback**: Tapping copy morphs the icon into a neon-green `✓` for 1.5s before reverting.
8. **Subtle Terminal Micro-Animations**:
   - **Blinking Terminal Cursor (`█`)**: Terminal green block cursor pulses at the end of streaming assistant text and active thinking blocks, vanishing cleanly on completion.
   - **Breathing Pulse Indicator**: Gentle opacity/scale pulse on active `●` tool and reasoning icons during generation.
   - **Smooth Accordion Transitions**: Prevents jarring UI jumps when opening thinking traces and tool logs.
9. **Token Telemetry Footer & Truncation Guard**:
   - Discrete monospace telemetry line concluding every assistant response:
     ```text
     Tokens: 520 in (cache: 384 • 74%) • 140 out • 660 total
     ```
   - Surfaces truncation diagnostics if reasoning exhausted output limits before completing the answer:
     ```text
     [⚠️ Token output limit reached during reasoning. Increase 'Max Output' in Settings to allow the model to complete its answer.]
     ```
10. **Prompt Input Dock**:
    - Clean terminal prompt input with leading `>` and unified `+` attachment sheet launcher.
    - Dynamic Send / Stop Crimson button.
11. **Categorized Settings (Tab 3: Tools & Search Engine)**:
    - Dual-engine search selector: `Tavily Search` | `Exa AI`.
    - Search Effort selector: `Standard / Fast` (Tavily basic / Exa fast) | `Deep / Comprehensive` (Tavily advanced / Exa neural).
    - Live Quota & Usage Monitor:
      - Tavily: Live query via `GET /usage` displaying `X / 1,000 requests (Free Tier)`.
      - Exa AI: Monthly request counter + 402 balance exhaustion notice.
    - Distinct API key management inputs for Tavily (`tvly-...`) and Exa AI.

---

## 5. Git & GitHub Actions Build Workflow

### Dual-Repository Strategy (Private Development vs. Public Release)
- **Private Development Repository (`origin`)**: `https://github.com/krishna9-md/ChatLLM-develope` — used for day-to-day development, incremental commits, and internal test/CI builds.
- **Public Release Repository (`public`)**: `https://github.com/krishna9-md/ChatLLM` — used exclusively for verified public releases.

### Release & Security Rules
1. **Explicit Confirmation Required for Public Release**:
   - **NEVER** commit or push to the public repository (`ChatLLM`) unless explicitly instructed and confirmed by the user.
2. **Zero Secrets in Repository & Dedicated Public Release Commit Log**:
   - **NEVER** write tokens, PATs, passwords, or authenticated remote URLs (`https://<TOKEN>@...`) into `AGENTS.md` or any tracked file. Pass credentials transiently via git/auth headers or local credential storage outside the repo.
   - Do **not** push raw private development commit history (`origin/main`) directly to the public repository.
   - Maintain a **separate, dedicated commit log for public releases** (e.g., via a `public-release` branch synced with `public/main`):
     - Initial public publish uses a clean orphan snapshot commit containing only verified source files and sanitized `AGENTS.md`.
     - Subsequent public releases create standalone, well-summarized release commits (e.g., `release: v1.x.y - <release summary>`) stacked on top of the public branch history, keeping public commit logs clean and independent from private dev commits.
3. **Development & Quality Gates**:
   - Changes verified locally with `flutter analyze --no-fatal-infos` (0 issues required) and `flutter test`.
   - Never commit sensitive keys; user API keys and settings are managed on-device.
4. **Automated CI/CD Pipeline (`.github/workflows/build-android.yml`)**:
   - Runs `flutter pub get`, `flutter analyze --no-fatal-infos`, and `flutter test`.
   - Signs `ChatLLM-Release.apk` using repository GitHub Secrets (`KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`) and publishes the release asset (`ChatLLM-Release.apk`) + artifact (`ChatLLM-Release-APK`).

---

## 6. Agent Operational Guidelines & Mandatory Pre-Commit Simulation Protocol

### Strict Quality & Simulation Mandates (Zero-Assumption Rule)
To prevent regressions, deadlocks, and connection hangs, **every code change must undergo an explicit multi-layer audit, simulation, and verification before committing or pushing**:
1. **No Blind Architectural Assumptions**:
   - Never inject experimental flags, OS-level database PRAGMAs (e.g., `PRAGMA journal_mode=WAL` inside callbacks like `onConfigure`), or network headers (e.g., `Connection: close` on SSE streaming endpoints) without verifying RFC specifications and native framework constraints.
2. **Mandatory Local Simulation**:
   - Before committing, write and run targeted unit tests or standalone simulation scripts (using `flutter test` or Dart test runners) that actively simulate:
     - Edge cases in SSE streaming (`[DONE]` vs premature `onDone`, partial chunk buffering, empty assistant streams).
     - Tool calling serialization, parameter parsing, and multi-turn role alternation.
     - Database operations (ensuring parallel reads/writes never block or deadlock).
3. **Execution Gate**:
   - Run `flutter analyze` (must yield 0 issues) and `flutter test` (100% pass rate) on all tests.
   - Any commit that fails simulation or introduces unverified behavior is strictly forbidden.

### Core Invariants
- **Zero Hardcoded Secrets**: All user credentials remain configurable via UI and stored in encrypted storage with local backup fallback.
- **Alternating Roles Invariant**: Never send multiple consecutive messages with the same role to LLM endpoints.
- **Fail-Safe Execution**: Tools must enforce strict timeouts and return graceful fallback text to keep the agent responsive at all times.
