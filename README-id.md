# ChatLLM

ChatLLM adalah client AI open-source untuk Android yang dibuat dengan Flutter. Aplikasi ini langsung terhubung dari HP ke API provider LLM (OpenAI, Anthropic Claude, atau gateway yang kompatibel dengan OpenAI) memakai API key milikmu sendiri, tanpa server proxy perantara.

Tampilannya memakai gaya terminal monospace gelap yang terinspirasi dari CLI tool seperti Aider dan Claude Code: chip lampiran yang ringkas, info token/cache per pesan, blok thinking yang bisa dilipat, dan tanpa bubble chat.

[English](README.md) | [Bahasa Indonesia](README-id.md)

---

## Daftar Isi

- [Filosofi Desain](#filosofi-desain)
- [Tampilan](#tampilan)
- [Fitur](#fitur)
  - [Provider & Manajemen Model](#provider--manajemen-model)
  - [Thinking & Reasoning Effort](#thinking--reasoning-effort)
  - [Web Search, Datasheet Fetch & Mode Riset](#web-search-datasheet-fetch--mode-riset)
  - [File, Video, Gambar & Data Tabel](#file-video-gambar--data-tabel)
  - [Code Interpreter & Artifacts Sandbox](#code-interpreter--artifacts-sandbox)
  - [Manajemen Sesi & Kontrol Konteks](#manajemen-sesi--kontrol-konteks)
  - [Background Streaming di Android](#background-streaming-di-android)
  - [Penyimpanan Lokal, Backup & Keamanan](#penyimpanan-lokal-backup--keamanan)
  - [Antarmuka & Slash Command](#antarmuka--slash-command)
- [Arsitektur](#arsitektur)
  - [Tech Stack](#tech-stack)
  - [Struktur Folder](#struktur-folder)
  - [Alur Request](#alur-request)
  - [Catatan Teknis](#catatan-teknis)
- [Lisensi](#lisensi)

---

## Filosofi Desain

ChatLLM **bukan** agen coding untuk mengedit repo git atau membangun proyek aplikasi besar di HP. Navigasi direktori dan patching kode multi-file lewat layar sentuh HP itu tidak nyaman dan memakan waktu.

Aplikasi ini dibuat untuk skenario yang memang cocok dilakukan dari HP: **riset teknis, baca datasheet atau dokumentasi, dan diskusi mendalam dengan santai**.

1. **Riwayat chat tidak dipotong diam-diam**
   Banyak aplikasi chat mobile memotong atau meringkas obrolan lama di belakang layar untuk menghemat biaya server. Di ChatLLM, semua riwayat chat tetap utuh selama masih masuk batas context window model. Kalau konteks mulai penuh, kamu sendiri yang memutuskan kapan meringkasnya dengan `/compact`.

2. **Riset berbasis data, bukan hafalan model**
   Model ringan atau hemat biaya (seperti Gemini Flash, Claude Haiku, atau DeepSeek) sering meleset jika dipaksa menjawab spesifikasi detail atau info terbaru hanya dari memorinya. Saat dipasangkan dengan `web_search` dan `web_fetch` (termasuk ekstraksi datasheet PDF), model tidak perlu menebak fakta—fokusnya tinggal membaca, membandingkan, dan merangkum sumber yang sudah diambil.

3. **Akses langsung ke API (BYOK)**
   Request dikirim langsung dari HP ke endpoint resmi provider atau gateway/proxy pilihanmu sendiri. Tidak ada server perantara yang menyimpan log obrolan; semua data tersimpan lokal di SQLite HP.

4. **Tampilan monospace yang enak dibaca**
   Jawaban teknis panjang, tabel, rumus matematika, dan code block disusun agar nyaman dibaca di layar HP—ada tombol copy satu ketukan, chip file yang ringkas, serta konversi simbol LaTeX ke Unicode.

5. **Diproses lokal di HP**
   Pemanggilan search, parsing PDF dan pemrosesan video, eksekusi JavaScript untuk hitung-hitungan, rendering diagram, hingga enkripsi backup dilakukan langsung di perangkat Android.

---

## Tampilan

### Riset, Thinking & Analisis

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/image/chat-technical-discussion.jpg" width="220" alt="Diskusi teknis dan statusline 2 baris" /><br />
      <sub>Diskusi teknis panjang &amp; statusline HUD 2 baris</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/datasheet-table-analysis.jpg" width="220" alt="Analisis datasheet dan tabel perhitungan" /><br />
      <sub>Baca datasheet &amp; tabel perhitungan</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/thinking-and-telemetry.jpg" width="220" alt="Blok thinking dan telemetri token" /><br />
      <sub>Accordion Thought process &amp; info cache/token</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <img src="docs/image/web-search-tool-card.jpg" width="220" alt="Kartu tool web search" /><br />
      <sub>Kartu <code>web_search</code> (intensi, query, output)</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/evidence-inspector.jpg" width="220" alt="Evidence inspector" /><br />
      <sub>Evidence inspector dengan filter sumber &amp; token</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/image/csv-attachment-and-interpreter.jpg" width="220" alt="Lampiran CSV dan code interpreter" /><br />
      <sub>Chip lampiran CSV &amp; <code>code_interpreter</code></sub>
    </td>
  </tr>
</table>

### Output Eksekusi & Pengaturan

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/image/code-interpreter-output.jpg" width="220" alt="Output JavaScript code interpreter" /><br />
      <sub>Output lokal JS <code>code_interpreter</code></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/image/settings-tools-search.jpg" width="220" alt="Pengaturan search engine dan context density" /><br />
      <sub>Pengaturan search engine, depth &amp; context density</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/image/settings-themes.jpg" width="220" alt="Pilihan tema terminal" /><br />
      <sub>8 pilihan tema terminal</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/image/settings-vault-backup.jpg" width="220" alt="Backup vault lokal terenkripsi" /><br />
      <sub>Backup &amp; restore vault lokal AES-256-GCM</sub>
    </td>
  </tr>
</table>

---

## Fitur

### Provider & Manajemen Model

- **Provider yang didukung**:
  - **Anthropic**: Mendukung Messages API native (termasuk hybrid thinking dan header prompt caching).
  - **OpenAI**: Mendukung Chat Completions API native.
  - **Custom gateway**: Bisa disambungkan ke endpoint apa pun yang kompatibel dengan format OpenAI (OpenRouter, LiteLLM, Ollama, Groq, DeepSeek API, 9router, atau proxy sendiri).
- **Session continuity**: Mengirimkan header session affinity (`X-Session-Id`, `session-id`, `x-session-affinity`) dan field kontinuitas agar gateway atau load balancer bisa mempertahankan routing dan prompt cache antar turn.
- **Daftar model diatur sendiri (`/model`)**: Tidak ada daftar model hardcoded. Kamu bebas menambah, menghapus, atau mengganti ID model lewat Settings atau langsung di chat melalui `/model` atau dengan mengetuk chip model di statusline atas.

### Thinking & Reasoning Effort

- **Accordion thinking**: Proses berpikir model reasoning ditampung dalam blok `Thought process` yang bisa dibuka-tutup, dilengkapi tombol copy dan kursor berkedip saat streaming.
- **Profil effort per model (`/effort`)**: Mengadopsi pola per-model variant ala Kilo. Setiap model menyimpan pengaturannya sendiri untuk level effort (`default`, `none`, `adaptive`, `low`, `medium`, `high`, `xhigh`, `max`) dan mode budget thinking (`auto`, `adaptive`, `manual`).
- **Mode `default` passthrough**: Jika diset `default`, ChatLLM tidak menyuntikkan field `reasoning_effort`, `thinking`, maupun `output_config` ke payload request. Model yang sudah membawa konfigurasi effort dari sisi server atau nama aliasnya tidak terganggu, sementara trace thinking tetap dicatat dari stream.
- **Peringatan batas output**: Jika generasi berhenti dengan `finish_reason: "length"` sebelum jawaban utama selesai, catatan kecil muncul di footer untuk menyarankan menaikkan `max_output_tokens`.

### Web Search, Datasheet Fetch & Mode Riset

- **Client-side tool loop**: Jika diaktifkan, model memutuskan sendiri kapan perlu memanggil tool (`web_search`, `web_fetch`, `code_interpreter`, atau tool workspace). ChatLLM menjalankan tool di HP, mengembalikan hasilnya ke model, lalu melanjutkan loop tanpa batasan kaku 5 iterasi. Proses bisa dihentikan kapan saja lewat tombol Stop (`CancelToken`).
- **Dua engine search (`web_search`)**:
  - **Tavily Search**: Mode `Standard` (`basic`, 1 kredit) atau `Deep` (`advanced`, 2 kredit, dengan potongan konten mentah). Cek sisa kuota langsung lewat `GET https://api.tavily.com/usage`.
  - **Exa AI**: Mode `Fast` atau `Neural`, dilengkapi penghitung pemakaian lokal dan deteksi `HTTP 402` saat saldo habis.
  - **Pengaturan kepadatan konteks**: Pilihan `compact`, `balanced` (default), dan `full` untuk mengatur seberapa banyak teks hasil search/fetch yang dimasukkan ke konteks prompt.
  - **Pembersihan URL & teks sampah**: Menghapus parameter tracking (`utm_*`, `gclid`, `fbclid`, `spm`, dll.), membuang teks navigasi/cookie banner, dan membatasi hasil duplikat per domain.
- **`web_fetch` untuk dokumentasi & datasheet**:
  - Mengekstrak tabel HTML menjadi format Markdown agar lebih mudah dibaca model.
  - Mengunduh dan membaca datasheet PDF multi-halaman secara langsung lewat `syncfusion_flutter_pdf` (hingga 25 MB / 1,2 juta karakter) dengan penanda `--- [Page X/Y] ---`.
  - Mendukung parameter `offset`, `max_chars` untuk paginasi, serta `query` untuk mencari kata kunci di dalam dokumen (misalnya pinout, register map, atau rating tegangan) tanpa memenuhi context window.
  - Menyimpan cache URL di memori selama 15 menit (maksimal 10 entri) agar paginasi atau pencarian lanjutan di halaman yang sama tidak perlu mengunduh ulang.
- **Mode Deep Research (`/deep`)**: Alur riset terstruktur yang memecah topik menjadi beberapa sub-query, mengambil data dari beberapa sumber, membandingkan klaim, lalu menyusun rangkuman dengan tautan referensi.
- **Mode Shopping & Cek Harga (`/shop`)**: Alur riset harga marketplace yang memisahkan unit utama dari aksesori/suku cadang, menandai anomali harga yang terlalu jauh di bawah pasar, merangkum tier penjual serta keluhan ulasan bintang rendah, dan menolak mengarang harga jika produk spesifik tidak ditemukan di marketplace lokal.
- **Evidence & Citation Inspector**: Di jawaban yang memakai `web_search` atau `web_fetch`, tombol `[Inspect Evidence]` menampilkan daftar sumber asli, domain, URL, estimasi token, serta pencarian teks kutipan.

### File, Video, Gambar & Data Tabel

- **File picker bebas ekstensi**: Bisa melampirkan source code, Markdown, teks, PDF, CSV/TSV, gambar, video, atau arsip lewat file picker Android.
- **Framing lampiran XML**: Lampiran dibungkus tag `<attachment filename="..." size="..." type="...">` agar isi dokumen tidak bocor ke tampilan prompt user, dengan batas ekstraksi hingga 1.000.000 karakter (~250k token) untuk dokumen teks dan kode.
- **PDF & kode**: PDF diekstrak langsung di HP memakai `syncfusion_flutter_pdf`; file kode dan teks dibaca sebagai UTF-8. Pratinjau file `.md`/`.txt` di atas 35.000 karakter memuat potongan awal lebih dulu dengan tombol `[Load Full File]` untuk memuat sisanya.
- **Sampling adaptif CSV/TSV**:
  - File dengan ≤ 50 baris dikirim utuh.
  - File dengan > 50 baris disampling menjadi metadata kolom + 5 baris awal + 2 baris akhir untuk menghemat pemakaian token, sementara isi lengkapnya tetap disimpan di memori untuk diolah oleh `code_interpreter`.
- **Gambar**: Mendukung kamera dan pilih banyak gambar dari galeri (`pickMultiImage`). Gambar diperkecil maksimal 800×800 (JPEG 75%) sebelum disimpan sebagai Base64 dan dikirim ke model vision. File SVG dibaca sebagai teks XML.
- **Lampiran video hybrid**: Mendukung kompresi video native lewat Android Media3, ekstraksi smart keyframes, atau mode otomatis, lengkap dengan pemutar pratinjau di dalam aplikasi sebelum dikirim.
- **Deskriptor biner/media**: File biner besar yang tidak dibaca mentah (`.zip`, `.bin`, `.mp3`, dll.) hanya disimpan sebagai metadata (path, ukuran, tipe) agar baris database SQLite tetap berada di bawah batas `CursorWindow` Android (2 MB).

### Code Interpreter & Artifacts Sandbox

- **Headless JS `code_interpreter`**: Menjalankan kode JavaScript secara lokal di runtime WebView headless (pre-warmed) untuk hitungan matematika presisi, statistik, simulasi cicilan, atau olah data tabel.
  - Tersedia helper bawaan: `getAttachedFile(name)`, `parseCsv(text, delimiter)`, dan `console.log(...)`.
  - Memakai antrean eksekusi berurutan dengan watchdog timeout 7 detik yang mendaur ulang runtime jika skrip macet.
- **Kartu tool ala Claude Code**: Pemanggilan tool ditampilkan dengan keterangan intensi, blok input/output yang bisa dilipat, status eksekusi, dan tombol copy.
- **Artifacts Sandbox & Mermaid viewer**:
  - Mendeteksi kontainer `<antArtifact>` serta code block `html`, `svg`, `jsx`, `tsx`, `react`, atau `mermaid`.
  - Menjalankan HTML/CSS/JS, SVG, React 18 (lewat Babel standalone), Tailwind CSS, Lucide icons, dan Chart.js di bottom-sheet WebView dengan scroll sentuh, zoom, tangkapan `console.log`, dan tombol simpan langsung lewat Storage Access Framework (SAF).
  - Merender diagram Mermaid (`flowchart`, `sequenceDiagram`, `classDiagram`, `stateDiagram`, `erDiagram`, `gantt`, `gitGraph`, `mindmap`) dengan dukungan zoom/geser dan ekspor ke `.mmd` atau `.svg`.
- **Session workspace**: Setiap sesi chat punya folder kerja sendiri (`workspaces/{sessionId}/`) yang bisa diakses model lewat `list_workspace_files`, `read_file`, `search_file`, `edit_file` (penggantian teks terarah), dan `write_file`. File hasil generasi bisa dilihat, dijalankan, diimpor, atau diekspor lewat menu `[files]`.

### Manajemen Sesi & Kontrol Konteks

- **Session compaction (`/compact`)**: Meringkas percakapan lama menjadi checkpoint teknis. Riwayat lama tetap ada di SQLite untuk dibaca ulang, sedangkan request API berikutnya hanya membawa ringkasan checkpoint dan pesan baru setelahnya.
- **Context Anchors**: Tekan lama pesan penting untuk menyematkannya ke Context Anchor. Isi pesan tersebut ikut disisipkan di lapisan system prompt agar tidak hilang setelah `/compact` atau saat diskusi makin panjang.
- **Session fork**: Mengkloning seluruh sesi dari AppBar/Drawer atau membuat cabang dari titik pesan tertentu (`Fork from here`) langsung di transaksi SQLite lokal.
- **Kontrol giliran chat**: Memasukkan ulang prompt lama ke kolom ketik (`reuse`), mengulang jawaban asisten (`retry`), tombol retry langsung saat API error, serta dialog konfirmasi sebelum menghapus sesi.
- **Ekspor Markdown & share**: Simpan transkrip sesi lengkap (prompt, catatan thinking, log tool, sitasi, dan token) langsung ke penyimpanan HP lewat SAF, atau bagikan lewat file sementara Content URI (`share_plus`) agar tidak membebani buffer Binder 1 MB Android.

### Background Streaming di Android

- **Foreground service (`StreamingService.kt`)**: Menyalakan foreground service bertipe `dataSync` selama proses streaming berlangsung agar koneksi tidak diputus Android saat aplikasi di-minimize.
- **Persistent WakeLock ala Termux**: Toggle manual `[WAKELOCK]` di HUD, drawer, dan Settings untuk mengaktifkan `PARTIAL_WAKE_LOCK` serta `WIFI_MODE_FULL_LOW_LATENCY`, lengkap dengan notifikasi persisten dan tombol `[Release WakeLock]` di panel notifikasi.
- **Izin & Doze exemption**: Menangani izin runtime `POST_NOTIFICATIONS` untuk Android 13+ serta menyediakan pintasan pengecualian penghemat baterai (`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`) di Settings.
- **Auto-reconnect & simpan parsial**: Mencoba menyambung ulang jika koneksi terputus sesaat, dan tetap menyimpan teks maupun thinking yang sempat diterima ke SQLite jika koneksi gagal pulih.

### Penyimpanan Lokal, Backup & Keamanan

- **SQLite dengan mode WAL**: Penyimpanan lokal yang aman terhadap akses paralel dengan parsing tipe defensif dan inisialisasi berbasis `Completer`.
- **Penyimpanan API key**: Menggunakan `flutter_secure_storage` (Android Keystore) dengan lapisan cadangan lokal agar key tidak hilang saat update APK.
- **Backup vault terenkripsi (`.chatllm` / `.json`)**:
  - Ekspor sesi, pesan, pengaturan, dan file workspace secara lokal tanpa cloud.
  - Mendukung enkripsi AES-256-GCM opsional memakai master password (PBKDF2-SHA256, 10.000 iterasi) yang dijalankan di background `Isolate` (`compute()`) agar UI tidak macet pada database besar.
  - Restore memakai batching `txn.batch()` per 500 baris dengan mode **Merge** atau **Replace All**.

### Antarmuka & Slash Command

- **Statusline HUD 2 baris ala Tmux**:
  - **Baris 1**: Persona aktif, chip model, engine search, jumlah file workspace, dan indikator mode aktif (anchor, WakeLock, `/deep`, `/shop`).
  - **Baris 2**: Meteran token konteks (`ctx: ...`) dan persentase prompt cache (`cache: ...%`).
- **Preset persona bawaan**: `General Assistant`, `Coding Assistant`, `Hardware & Embedded Engineer`, `Maker & Hardware Prototyper`, `Deep Research Agent`, `Polyglot Translator`, dan `Creative Writer`.
- **8 tema terminal (`/theme`)**: `Default Flat`, `Dracula`, `Nord`, `Monokai`, `Solarized Dark`, `Cyber Neon`, `Gruvbox`, dan `Catppuccin`.
- **Matematika & tautan eksternal**: Mengubah notasi LaTeX umum di luar code block menjadi karakter Unicode dan membuka link dari Markdown maupun sitasi di browser bawaan HP (`url_launcher`).
- **Slash command (`/`)**:
  - `/deep <topik>` — Jalankan alur riset mendalam
  - `/shop <barang>` — Jalankan cek harga dan verifikasi listing marketplace
  - `/compact` — Ringkas riwayat obrolan menjadi checkpoint
  - `/model [nama]` — Buka pemilih model atau ganti model langsung
  - `/effort [level]` — Atur reasoning effort untuk model aktif
  - `/theme [nama]` — Ganti palet warna terminal
  - `/clear` — Mulai sesi baru
  - `/help` — Tampilkan daftar perintah

---

## Arsitektur

### Tech Stack

| Lapisan | Komponen / Library | Fungsi |
|---|---|---|
| Framework | Flutter (Dart 3.x) | Antarmuka Android |
| State Management | `flutter_riverpod` | Pengelolaan state reaktif & dependency injection |
| HTTP & Streaming | `dio` | SSE streaming & pembatalan request (`CancelToken`) |
| Database Lokal | `sqflite` | Database SQLite (WAL mode & transaksi batch) |
| Penyimpanan Key | `flutter_secure_storage` | Enkripsi API key via Android Keystore |
| Kriptografi | `encrypt`, `crypto` | AES-256-GCM & PBKDF2 di background `Isolate` |
| Parsing PDF | `syncfusion_flutter_pdf` | Ekstraksi teks PDF di perangkat |
| WebView & JS Runtime | `webview_flutter`, `webview_flutter_android` | Sandbox artefak, Mermaid viewer & `code_interpreter` |
| File & Share | `file_picker`, `share_plus`, `url_launcher` | Simpan/buka file SAF, share Content URI & buka browser |
| Media | `image_picker`, `androidx.media3` (Kotlin) | Kamera/galeri & kompresi/keyframe video native |
| Native Android | Kotlin (`StreamingService.kt`) | Foreground service, `WakeLock`, `WifiLock` |

### Struktur Folder

```text
lib/
├── core/
│   ├── constants/          # Key storage, nilai default, batasan
│   ├── database/           # CRUD SQLite, WAL setup, operasi batch
│   ├── security/           # Pembungkus secure storage & SharedPreferences
│   ├── services/           # Service dokumen, video, workspace, thinking, backup & lock
│   ├── theme/              # 8 palet warna terminal CLI
│   └── utils/              # Preprocessor LaTeX ke Unicode
├── features/
│   ├── agents/models/      # Preset persona
│   ├── chat/               # Model chat, ChatNotifier, ChatScreen & HUD
│   ├── providers/adapters/ # Adapter Base, OpenAI-compatible, dan Anthropic
│   ├── settings/           # Pengaturan (Providers, Reasoning, Tools, Theme/Backup)
│   └── tools/              # web_search, web_fetch, code_interpreter, workspace tools
└── main.dart
```

### Alur Request

```text
Prompt User + Lampiran (File / Gambar / Video)
  │
  ▼
DocumentService / VideoProcessorService / WorkspaceService
  │  Ekstrak PDF/teks, sampling CSV (>50 baris), resize gambar,
  │  kompres video atau ambil keyframes, simpan file ke workspace
  ▼
SQLite (WAL) & ChatNotifier
  │  Simpan pesan user, sisipkan Context Anchors & checkpoint /compact,
  │  terapkan profil ThinkingTransform per model
  ▼
BackgroundLockService (StreamingService.kt)
  │  Jalankan Android Foreground Service + WakeLock + WifiLock
  ▼
ProviderAdapter (OpenAI / Anthropic / Custom Gateway)
  ├──► Chunk SSE (teks, thinking, telemetri token & cache) ──► UI Live
  └──► Ada tool call? (web_search, web_fetch, code_interpreter, workspace)
         │
         ▼
       Eksekusi lokal di Android ──► Hasil dikirim balik ──► Lanjut turn berikutnya
  │
  ▼
Stream Selesai
  └─► Lepas lock service sementara, simpan token/cache & artefak workspace
```

### Catatan Teknis

- **Telemetri cache lintas provider**: Menyeragamkan metrik cache dari berbagai format respons (`cache_read_input_tokens` di Anthropic, `prompt_tokens_details.cached_tokens` di OpenAI/gateway, `cachedContentTokenCount` di Gemini, `prompt_cache_hit_tokens` di DeepSeek) menjadi satu persentase di HUD dan footer pesan.
- **Aturan alternating roles**: Hasil dari beberapa tool dalam satu giliran digabungkan menjadi satu pesan `user`, dan adapter memindai riwayat ke belakang agar setiap `tool_use_id` terpasang rapi sesuai aturan ketat `user -> assistant -> user` milik Anthropic.
- **Backup database besar**: Proses ekspor mengambil map SQLite secara langsung (`getSessionMaps()`, `getAllMessageMaps()`) dengan format JSON rapat dan memindahkan komputasi PBKDF2/AES-256-GCM ke `compute()` di isolate terpisah, menjaga aplikasi tetap responsif saat menangani database di atas 80 MB.

---

## Lisensi

Proyek ini dilisensikan di bawah [MIT License](LICENSE).
