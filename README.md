# vTorrent

A native **Flutter desktop client for qBittorrent** that remote-controls one or more qBittorrent instances through the Web API v2. It is designed as a focused, fast replacement for the qBittorrent WebUI on macOS, with a clean path to Windows and Linux later.

> vTorrent is an independent project. It does not include, modify or bundle qBittorrent.

## Highlights

- **Live transfer console** — virtualised, sortable torrent table with no checkbox column. Select with click, ⌘/Ctrl-click, Shift-click, Shift+↑/↓ or navigate with ↑/↓/Home/End/PageUp/PageDown and ⌘A. Columns are resizable and can be reordered by dragging headers. Double-click a torrent to open details; double-click it again to close. Right-click any column header to show/hide columns via a checkbox menu (all columns toggleable) in the transfer, tracker and peer tables. Status/category/subcategory/tag/tracker filters, search, context menu and drag-and-drop `.torrent` files.
- **Full torrent control** — start/stop, force start, remove (with optional file deletion), recheck, reannounce, priority, automatic management, sequential download, first/last piece priority, super seeding, location, rename, category, tags, comment, per-torrent speed limits, share limits, export `.torrent`, copy magnet link.
- **Collapsible, resizable filters** — sidebar width is a persisted percentage (default 14%, drag 12%–32%, double-click to reset) with a collapse strip; Statuses starts expanded while Categories, Tags and Trackers are collapsed by default with counts and active-filter summaries.
- **Torrent details** — an overlay drawer on the right that keeps the table at full width. Defaults to **50% of the page width**, drag its left edge to resize between **30% and 80%** (double-click the handle to reset; Esc closes). Includes General (with live piece map and responsive two-column layout), Files (priorities, rename, streamed download of completed files to disk), Trackers (shared data table with status, URL, tier, seeds, peers and leechers; DHT, PeX and LSD pinned first with their real working status and no context menu; edit/remove/copy via right-click; message and downloaded columns appear when wide) and Peers (shared data table ordered by default Country, Address, Port, Connection, Flags, Client, Progress, Download, Upload, Downloaded, Uploaded, Relevance, Files, with plain-text progress; copy/ban via right-click; live refresh and add peers) plus Web seeds. General shows the downloaded piece count and copies an info hash when clicked. Trackers, Peers and Web seeds fill their tabs and inherit the transfer table's sorting, resizing, column drag-reordering, multi-selection, keyboard navigation and non-modal context menus; adding trackers/peers/web seeds (and removing web seeds) lives in row and blank-space right-click menus.
- **Add torrents** — magnet/HTTP(S) links, `.torrent` files, drag-and-drop, save path with remote folder browser, category, tags, stopped/paused add, sequential, first/last piece, automatic management, content layout.
- **Global controls** — the transfer toolbar (filter toggle, Clear, Add/Start/Stop/Remove, search) is merged into the single compact main top bar on the Transfers page; live download/upload speeds with an inline warning chip showing the active global/alternative speed limit; icon-only alternative speed toggle; combined Speed limits dialog for both global and alternative limits; session pause/resume first on newer servers. Free disk space and External IP (with icons) live in the bottom status bar.
- **Search** — multiple search jobs, plugin/category selection, live results, name/seed/size filters, send results to qBittorrent, plugin manager (install, enable, uninstall, update).
- **RSS** — folders, feeds, read state, article list, one-click add to qBittorrent, auto-download rule editor, preview matches, clone/rename/delete rules.
- **Options** — a single settings home with server preferences (Behavior, Downloads, Connection, Speed, BitTorrent, RSS, WebUI, Advanced) plus a separate **vTorrent** tab for local app settings (theme, row density, double-click action, confirmations, refresh interval). Server edits send only changed fields; local edits save as a draft and preserve structural settings such as column widths and drawer size. Write-only secrets (WebUI, proxy, SMTP, DynDNS passwords) are never read back or displayed.
- **More tools** — Statistics with a live speed chart, Torrent Creator (server-side path, formats, piece size, tasks, save resulting `.torrent`), Execution log (General + Blocked IPs using the shared sortable, resizable, reorderable data table with row selection, keyboard navigation and context menus; live filtering, copy), download cookies manager, API-key rotate/delete, About, guarded qBittorrent shutdown.
- **Secure profiles** — multiple saved connections, Keychain-backed passwords/API keys, optional per-profile self-signed TLS exception or SHA-256 certificate pin, API-key authentication.
- **Desktop-focused** — dark/light/system themes, native-feeling keyboard shortcuts (⌘1–⌘5, ⌘,; Enter toggles torrent details, Esc closes them, `/` focuses the torrent search), local vTorrent settings live inside Options (⌘, jumps straight to that tab).

## Requirements

- macOS 13 or newer (macOS-first build; Flutter desktop code is cross-platform-ready).
- Flutter 3.47+ (Dart 3.13+), Xcode with CocoaPods.
- A reachable qBittorrent WebUI running **qBittorrent 4.6.x – 5.3.x** (Web API 2.8+), with a username/password or an API key (qBittorrent 5.2+).
- Network access from this Mac to the WebUI port (default `8080`).

## Quick start

```bash
flutter pub get
flutter run -d macos
```

On first launch, enter the WebUI address (for example `http://localhost:8080` or `https://qbt.example.com`), your qBittorrent WebUI username and password, test the connection, then save & connect.

The app stores non-secret profile metadata under its application-support folder and keeps passwords/API keys in the macOS Keychain. HTTPS certificates are verified by default; self-signed setups can enable **TLS & certificate options → Allow self-signed certificate**, optionally pinning the SHA-256 fingerprint.

### Build a release app

```bash
flutter build macos --release
open build/macos/Build/Products/Release/vTorrent.app
```

For distribution outside your Mac, sign and notarize with your Apple Developer ID. The Xcode project (`macos/Runner.xcworkspace`) already includes the required sandbox entitlements: outgoing network connections, user-selected file read/write, and Downloads access.

## Demo mode (no qBittorrent needed)

A deterministic fake qBittorrent server ships with the project. It simulates 1000 live torrents (open-source software/ISOs, Creative Commons/public-domain movies, music and books), ~30 diverse peers per torrent, per-torrent realistic piece counts/sizes with scattered piece maps, multiple public trackers from ngosang/trackerslist, complex nested folder/file trees, categories, tags, preferences, search results, RSS feeds/rules, logs, cookies and torrent-creator tasks, with incremental sync deltas.

```bash
# Terminal 1 — fake qBittorrent Web API (http://127.0.0.1:8088, admin / adminadmin)
dart tool/fake_qbt_server.dart --port 8088

# Terminal 2 — launch the app auto-connected to the demo server
flutter run -d macos \
  --dart-define=VTORRENT_DEV_URL=http://127.0.0.1:8088 \
  --dart-define=VTORRENT_DEV_USER=admin \
  --dart-define=VTORRENT_DEV_PASSWORD=adminadmin
```

`VTORRENT_DEV_URL` is an opt-in developer switch compiled in only when explicitly passed with `--dart-define`. It connects using in-memory credentials and never writes to the real profile store or Keychain.

> Use `dart tool/fake_qbt_server.dart` rather than `dart run` if your Flutter setup eagerly runs build hooks for desktop plugins.

### Host the fake server on a Dart-only machine (e.g. Debian)

The fake server uses only the Dart SDK (`dart:io` and the pure-Dart preference schema) — no Flutter install and no `pub get` are required. Copy the two files preserving their relative layout:

```bash
# On the Debian server
mkdir -p /opt/vtorrent/tool /opt/vtorrent/lib/features/preferences
# copy tool/fake_qbt_server.dart -> /opt/vtorrent/tool/
# copy lib/features/preferences/preference_schema.dart -> /opt/vtorrent/lib/features/preferences/

dart /opt/vtorrent/tool/fake_qbt_server.dart --host 0.0.0.0 --port 8088
```

Then point vTorrent at `http://<debian-host>:8088` with username `admin` / password `adminadmin`. `--host` defaults to `127.0.0.1` for local use; use `0.0.0.0` (and firewall/reverse proxy as appropriate) to accept remote connections.

## Architecture

```text
Flutter UI (screens, dialogs, virtualised table)
        │  Riverpod state / dependency injection
        ▼
SessionController + SyncEngine  ── polls sync/maindata?rid=… (adaptive backoff, re-login, stale-data banner)
        │
        ▼
QbtClient (Dio on dart:io HttpClient)
        │  cookies, Origin/Referer headers, TLS policy, multipart, version adapter
        ▼
qBittorrent Web API v2  ◄──── HTTPS / HTTP ────  your qBittorrent instance
```

Key source areas:

| Path | Responsibility |
| --- | --- |
| `lib/data/qbt_client.dart` | Typed Web API v2 client: auth, cookies, TLS, errors, endpoints |
| `lib/data/capabilities.dart` | Web API version parsing and feature flags |
| `lib/data/sync_merger.dart` | Pure reducer for full and incremental `sync/maindata` payloads |
| `lib/state/app_providers.dart` | Riverpod controllers: settings, profiles, session, polling, selection |
| `lib/data/local_store.dart` | JSON profile/settings storage and Keychain secret abstraction |
| `lib/features/transfers/` | Transfer console, table, details, add dialog, action dialogs |
| `lib/features/preferences/` | Generated preference catalog + schema-driven editor |
| `lib/features/search`, `rss`, `logs`, `creator`, `cookies`, `statistics`, `about` | WebUI parity modules |
| `tool/fake_qbt_server.dart` | In-memory qBittorrent simulator for development and tests |
| `test/` | Unit, client-contract and end-to-end widget tests |

### Version compatibility

vTorrent targets **qBittorrent 4.6.x through 5.3.1 (Web API 2.16.2)** and gates newer features by capability rather than assuming a single server version:

- qBittorrent 5.x uses `/torrents/start|stop` and `stopped*` state names; 4.x uses `/torrents/resume|pause`, `paused*` states and the `paused` add parameter.
- Login handles `200 Ok.`, `204 No Content`, `401` failure and `403` IP ban responses; cookie names and values are taken from `Set-Cookie` (e.g. `SID`, `QBT_SID_<port>`).
- Add-torrent responses support both legacy `Ok.`/`Fails.` and structured 5.2+ `(202/409)` count objects.
- Share-limit action/mode parameters, tracker tier editing, cookie manager, API keys, session pause/resume, completed-file download, category share limits and torrent creator are enabled only when the server reports the required API version.
- Fields not reported by the connected server are hidden from the Preferences editor.

### Security model

- No embedded browser or WebView; UI is Flutter, API calls are made directly by the app.
- Passwords and API keys are stored via the platform secure store (`flutter_secure_storage`). On macOS the legacy Keychain is used (`usesDataProtectionKeychain: false`) so no provisioning profile is required for local builds.
- Session cookies stay in memory only and are never written to disk.
- TLS verification is on by default. The per-profile self-signed exception is scoped to that profile's HTTP client; an optional SHA-256 certificate fingerprint pin is stricter than blanket trust.
- Logs and diagnostics never include credentials. API key rotation/deletion is explicit and confirmed.
- Destructive operations (remove torrents, delete files, recheck, shutdown, delete categories/tags/rules/plugins) are confirmed, and “also delete downloaded files” is an unchecked opt-in.

## Testing

```bash
flutter analyze
flutter test
```

- **33 unit, client-contract and end-to-end widget tests** cover sync merging, version capabilities, formatting, secure profile logic, real-HTTP client calls against the demo server, legacy/newer API compatibility with inline mock servers, and end-to-end UI suites driving the real app against the fake qBittorrent server.
- The widget tests exercise onboarding, profile/secret abstractions, live filtering/search, the details tabs, start/stop, adding and removing torrents, Search, RSS, Logs, Preferences saving, Statistics, Cookies, Torrent Creator and About.
- **macOS Keychain integration test** (runs the real sandboxed app with the platform secure storage):

```bash
flutter test integration_test/keychain_test.dart -d macos
```

- Real-server smoke testing is recommended for your own qBittorrent setup, especially self-signed HTTPS, reverse-proxy subpaths and your installed search plugins.

## Known scope and follow-ups

- RSS import/export of rules and API-key management are implemented for API-key rotation/deletion; RSS rule import/export UI is not included because it requires Web API 2.17+ (post-5.3.1) endpoints.
- Search plugin download support depends on the server's Python/plugin installation.
- Instant search/Torrent Creator operations run on the qBittorrent server; vTorrent only provides the UI and transfers resulting files.
- Windows and Linux packaging are not wired up yet; the Dart code avoids platform-specific APIs, and only the macOS runner is checked in.
- Auto-update, tray icon and multi-window support are not part of this version.
