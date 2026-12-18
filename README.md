# CipherRelay

A cross-platform Flutter GUI for encrypted proxy client.

On Windows, Linux and standalone macOS, choose **Local proxy → ⋮ → Start local port only** on the dashboard. Applications can connect to the configured port on `127.0.0.1`. The next ordinary connection uses the saved preferences. **Stop and restore network settings** closes the listener, waits for TUN cleanup and retries pending network recovery.

Desktop TUN and Android VPN block captured non-DNS UDP by default. In **Proxy Configuration**, enable **SOCKS5 UDP** to use a compatible server or explicitly enable **Direct UDP fallback** to allow that traffic outside the proxy when SOCKS5 UDP is off. Upgrades preserve saved settings. Check both switches on older installations.

On Windows, **Nodes → Test all** checks each proxy through an encrypted session.
With 2.3.1 and native 0.9.1, TUN confirms a physical host route for QUIC dials
and for native TCP connections that Windows rejects with error 10049. The same
IP is routed on the physical interface for other apps while the route exists.
Temporary routes expire after the last connection closes. Select a failed node
to read or copy its full diagnostic, including the final Windows error.

## Traffic usage

**Usage** keeps 30 local calendar days, including today. Switch between 7 and
30 days, select a date on the chart or calendar, and choose **Daily** or
**Period** to rank nodes. Tap a row for its own history. A phone shows the
same controls above a stacked list. **More** holds additional destinations
when five navigation slots are insufficient.

The dashboard counts uploads and downloads successfully forwarded through
proxy nodes. A fallback charges only the successful endpoint. Direct and
bypassed connections, node probes and protocol overhead are excluded.
Local-only runs leave the stored counters unchanged. Historical totals start
with the first connection on a version that records usage. A visible dashboard
refreshes the current day while connected. The authenticated desktop API and
MCP tool expose the same counters through `GET /v1/usage` and
`get_traffic_usage`.

## macOS editions

CipherRelay (formerly Proxy UI) keeps a direct-download edition and a separate
Mac App Store target. The direct edition produces `CipherRelay.app` and keeps
its privileged helper, system proxy, LAN access and process bypass. The
`appstore` scheme produces sandboxed `CipherRelay.app` with its own bundle
ID and Packet Tunnel extension. See [the store build guide](docs/macos-app-store.md).
Version 1.2.16 (42) was submitted on 14 September 2026; it has not passed App Review.

## Application and package names

Every platform displays **CipherRelay**. The Windows executable is
`CipherRelay.exe`, Linux runs `CipherRelay`, and iOS/macOS produce
`CipherRelay.app`. Both macOS editions use this name but keep separate bundle
IDs and settings; use separate installation folders to keep both editions.
Replace old shortcuts that still point to `proxy_ui` after installing an update.

App IDs, Dart imports (`package:proxy_ui`), settings keys, Windows installer ID,
and Windows startup/single-instance identifiers retain their existing values.
Linux keeps GTK ID `com.proxyui.proxy_ui`, which also owns its settings directory.
The native `http_proxy` library and CLI program names are unchanged.

Delivery filenames use
`cipherrelay-v<version>-<build>-<platform>-<architecture>.<extension>`.
`scripts/release_artifact_name.py` reads the version from `pubspec.yaml`; use it
for local packages as well as the desktop workflow:

```sh
python3 scripts/release_artifact_name.py macos universal dmg
python3 scripts/release_artifact_name.py windows x64 zip
python3 scripts/release_artifact_name.py linux x64 tar.gz
python3 scripts/release_artifact_name.py android arm64-v8a apk
python3 scripts/release_artifact_name.py ios arm64 ipa
```

The Windows `production` Fastforge jobs target the x64 CI bundle; their
`artifact_name` templates in `distribute_options.yaml` use the same convention,
with `-setup.exe` for the installer. Its `executable_name` points to
`CipherRelay.exe`. ZIP naming is configured in `distribute_options.yaml`, not
an unused ZIP `make_config.yaml`.

The release workflow builds and signs Android APKs for all three supported
ABIs. Increment the build number before packaging. The signer uses the
established Android certificate from the `android-release` environment. iOS
packages are built and signed locally.
Android retains `com.proxyui.proxy_ui`, Apple direct apps retain
`com.proxyui.proxyUi`, and the Mac App Store edition retains
`com.proxyui.proxyUi.store`.

## Website rules and local control

On Windows, Linux, direct-download macOS and Android, open **Website rules → Route graphs** (2.1.0 with native 0.7.0).
Choose up to eight endpoints in priority order and set a timeout per node.
You can make a graph the default for unmatched sites. An exact domain, `*.example.org:443` for subdomains on port 443, or a hostname
glob such as `*media*` can use a different graph, a pinned TCP/QUIC node or a
direct connection. Select the rule count in **Website rules** to change the
profile's 1024-rule default. The app rejects a limit below the saved rule count.
**Test URL** matches the host and effective port without sending traffic. URL paths and queries are ignored.

When setup fails, the next eligible node takes over. If all nodes fail the connection stops.
Existing streams and application data are never replayed. Clear the default to restore the usual upstream and automatic routing policy.

### Choosing a node

With 2.8.3 and native 0.13.5, selecting a catalogue node starts in
**Automatic**. A previously selected address upgrades automatically when
it exactly matches one catalogue entry. The client prefers verified v3 for
each service and tries QUIC first on a cold tie. A manual TCP or QUIC choice
pins the carrier and retains version negotiation. Each node keeps its own
saved choices. A typed server address negotiates on that socket alone.
Explicit upstream policies take precedence.

Leave **Require v3** off for automatic selection with compatibility for
authorized older endpoints. Enabling it rejects legacy sessions. When a
relay only confirms its management connection, the client checks the actual
exit within the connection timeout. A compatible primary keeps priority over
a v3 backup. Route details distinguish a pending check, a confirmed exit and
a missing reply. Verified v3 minimums still apply. Existing sessions keep
their original version.

In **Website rules → Route graphs**, tap a node to compare its known TCP
and QUIC addresses at one priority. Expand
the node to add just one carrier. For QUIC first and TCP as backup, add
those two entries separately. A priority shares one timeout. Each graph
holds up to eight endpoints. Saved chains retain their order.

**Open connections** shows the actual session versions. **Next connection**
is the current prediction. **Route details** separates entry reachability,
forwarding quality and v3 support. When the relay has confirmed management
only, the client leaves the forwarding version unconfirmed. An explicit
legacy-only forwarding offer is shown as v3 unsupported.

If saving **Prefer v3** in 2.8.0 stopped traffic on a legacy relay, open
the affected graph and choose **Restore automatic selection**. Check the
addresses before confirming. Keep the restriction if v3 is mandatory.
Verified v3 minimums stay in force. A manual connection can also select
one carrier on an existing automatic upstream without deleting the others.
These controls apply to native website routing. iOS and the Mac App Store
edition use a separate packet tunnel.

### Route activity and controls

CipherRelay shows single-node connections and graphs in the same 3D
galaxy. Move the pointer over empty space for a gentle change of perspective,
drag to orbit, and pinch or scroll to zoom. Select a planet to focus on it.
Close the panel to return to your viewing angle or reset to the initial view.

Starting with 2.4.1, the galaxy opens at rest. Lights follow equal-width
curves from this device to a named graph and its exits while you move the
camera. They stop in place as the camera settles. An open connection or a
traffic update cannot start an animation. The dashboard and node map share
one traffic sample per second while visible.

Light density reflects successful selections in the last minute. A ring
marks an open stream. Faint lines mark previously used exits and dotted
lines show standby paths. Reduced motion keeps static paths and counts.

For graphs with same-priority alternatives, the bottom bar shows the preferred
carrier and port for the next connection. Tap that choice to locate its endpoint.
Tap a priority group to inspect the selection reason, forwarding quality and
connections on each path. Earlier connections may still use another path.
The carrier describes the entry connection. A QUIC relay can use a legacy
session for forwarded traffic and v3 for management. The path shows both
protocols when the native library reports them.
The client reads the local decision every two seconds while the view is active.
Saved order means no measured alternative has displaced the configured choice.
Graphs without groups retain their numbered flags and fallback order.
Tap a flag to locate its exact TCP or QUIC endpoint. Use **Set priority** in the graph editor
to move a pin to any position. Tap the dashboard connection status to find the
displayed upstream or default graph. The traffic row locates the leading exit
across graphs, preferring open streams.

With native 0.10.0, shared DNS captured by TUN can use the next eligible pin
in the default graph if the preferred proxy fails to connect. DNS sockets owned
by excluded processes keep their physical route. Website rules cannot redirect
captured DNS. An explicit external upstream still takes priority for DNS.

**Use this node** selects the upstream and pauses all graph bindings for
new connections. Direct and fixed-node rules keep their priority. Choose
**Resume graphs** to restore the bindings. **Make first choice** moves a pin
or inserts it at the front, keeping all other candidates in order. A full
graph allows reordering. In single-node mode, promoting a pin in a bound graph
also resumes graph routing, as indicated in the dialog. REST and MCP examples
for both actions are in **Agent access**.

Tap a graph to see its website bindings, timeout, ordered pins and counts. Tap an
exit for its node details. **Proxy Configuration** shows the graph separately from
the ordinary server. Editing the graph from there keeps unsaved server changes.
New graph names accept keyboard and IME input as soon as the dialog opens.

**Scheduler** shows the next check, the latest result and recent recoveries.
The native listener monitors graphs with open connections or recent traffic, sharing checks across matching endpoints.
It checks every 30 seconds by default, retries failures after 10 seconds and retires idle graphs after five minutes.
For a proxy with a separate control key, select **Transport only** in probe settings.
This mode only checks whether the configured transport opens.

On desktop, **Website rules → Agent access** and **Subscription → Local control API** share a loopback address and
a separate bearer token, both kept across restarts. Agents connect to its MCP
server at `http://127.0.0.1:<PORT>/mcp`; **Connect an agent** copies the setup
below with your port and token filled in.

```sh
# Claude Code
claude mcp add --transport http --scope user cipherrelay http://127.0.0.1:<PORT>/mcp --header "Authorization: Bearer <TOKEN>"
```

```toml
# Codex: ~/.codex/config.toml
[mcp_servers.cipherrelay]
url = "http://127.0.0.1:<PORT>/mcp"
http_headers = { Authorization = "Bearer <TOKEN>" }
```

JSON clients such as Cursor or a project's `.mcp.json` take an entry with
`"type": "http"`, the same `url`, and the `Authorization` header under
`headers`. **Agent access** includes REST and MCP examples for configuring nodes,
graphs, website rules and probes. Use `resolve_route` to preview a URL,
`get_node_health` to inspect reachability and `run_node_probe` to queue a check.
`GET /v1/openapi.json` describes the REST contract. See the
[routing guide](https://github.com/acking-you/proxy-everything/blob/dev/docs/routing.md) for examples.
Keep the token out of URLs, logs and prompts.
**Issue a new token** on the card replaces it.

## App proxies

The **App proxies** sidebar configures Claude natively and creates per-app
launchers for Codex and other apps on macOS (direct download) and Windows.
Installed apps are listed with their own icons and set up in one click with
the current Proxy port; ports and host bypass rules stay editable per app, and
`*oa*` is direct by default.
See [setup, matching semantics and limitations](docs/app-launchers.md).

## Interface language

The translate button in the global title bar selects **System default**,
**简体中文**, or **English**. The selection is saved across launches and updates
navigation, proxy controls, nodes, subscriptions, logs, settings, dialogs, and
tray menus without restarting the proxy or TUN. The same control in the TUN
guide changes the application language. Original native logs, process names,
paths, and executable commands remain intact.

Translations use Flutter `gen-l10n` with `lib/l10n/app_en.arb` and
`lib/l10n/app_zh.arb`. Add matching entries to both files, then run
`fvm flutter gen-l10n` from this directory. Generated localization sources are
ignored; normal FVM builds regenerate them.

Windows bundles Noto Sans SC (variable weights 100–900) and loads it before
the first frame. Both themes use it, including as the Chinese fallback for
monospace log text. Font loading needs no network access. The asset and its
SIL Open Font License are scoped to Windows, so other platform packages keep
their existing typography and size. The upstream font is unmodified from
[Google Fonts commit a85815a](https://github.com/google/fonts/tree/a85815a42757630ce188fdad368c2dfc444d4773/ofl/notosanssc).

## Updates

Updates are only ever looked for when the user presses **Check for updates** in
the title bar. Nothing is fetched in the background and nothing is offered
unprompted. The check reads `release-manifest.json` from the latest release
(through the local proxy while it runs) and trusts it only if
`release-manifest.json.sig` is a valid Ed25519 signature of its exact bytes by
the key built into the app. If the release is newer, one confirmation starts
the update:

| Installation | What happens |
|--------------|--------------|
| macOS (Developer ID) | The disk image is checked against the manifest, its app must be signed by team `5T7QB722FM`, accepted by Gatekeeper and carry the expected bundle id and build. The app then quits through its normal path, a helper swaps the bundle and reopens it. |
| Windows installer | The installer is checked against the manifest; the app quits, the installer runs silently (one UAC prompt) and the app reopens. |
| Windows portable, Linux | The archive is checked and saved to Downloads for the user to unpack. |
| Android | The package matching the device's ABI is checked and handed to the system installer, which asks the user to confirm. |
| iOS, Mac App Store | Not offered: the store updates these builds. |

The release workflow verifies each APK's application ID, effective version
code, ABI, native library and certificate before signing the update manifest
with the separate `UPDATE_SIGNING_KEY` secret. To publish Android for an
existing release, bump the build in `pubspec.yaml` and run
`android-hotfix.yaml` from `main` with `release_tag` and `lib_version`.

Debug builds verify an update but never replace themselves. Set
`CIPHERRELAY_UPDATE_FEED` to a directory URL holding a release's files to try
the flow against a local copy.

## Features

With the matching native library, all native TCP, UDP and ICMP sessions use
encryption, including HTTPS handshakes and node probes. There is no encryption
toggle or per-IP codec setting. Older saved values are ignored; the existing
wire format and FFI layout remain compatible. The optional v3 setting selects
a newer encrypted protocol and requires upgraded nodes; it does not turn
encryption on or off. Direct and external HTTP/SOCKS routes keep their own
protocols. Build/stage the matching native library before using this UI change.

- **TUN DNS ordered fallback & live switcher (2.0.23+100)**: With native 0.6.21, proxied TUN DNS defaults to the ordered sequential fallback chain (`223.5.5.5 → 119.29.29.29 → 223.6.6.6 → 8.8.8.8 → 1.1.1.1`) when left blank, and can be switched in one click between Default fallback, Cloudflare (`1.1.1.1`), Google (`8.8.8.8`), Quad9 (`9.9.9.9`), AliDNS (`223.5.5.5`), DNSPod (`119.29.29.29`) or a custom IP directly from the Dashboard or Config dialog without restarting TUN. macOS TUN also reconciles bypass routes, per-service DNS and physical egress automatically across Wi-Fi/Ethernet network changes.
- **TUN ping (1.2.20+46)**: With native 0.4.34 and an updated native proxy exit, TUN forwards IPv4/IPv6 Echo to the real target. The exit needs OS permission for ICMP sockets. Existing TCP/UDP and default legacy protocol stay compatible with old nodes. External HTTP/SOCKS exits and arbitrary IP protocols are not supported by this Echo extension.

- **Low-latency encrypted transport v3 (1.2.19+45)**: Requires native 0.4.33 on the client and every relay/server. The switch encrypts TCP, UDP and control without an extra handshake round trip. Fresh sender salts separate connections/directions; whole-connection replay protection is not promised. Default off retains legacy compatibility. Failures never silently downgrade. Mac App Store Packet Tunnel remains legacy-only.
- **Connection recovery (1.2.17+43)**: Paired with native 0.4.31, Windows refreshes physical egress for new sessions after network changes. Native handle operations are serialized, cleanup runs off the UI thread, logs are bounded, and connection status is checked independently of logs. See the parent repository's `docs/network-resilience.md` for limits and validation.
- **Node galaxy**: The node catalogue opens as a 3D map. Each country is a star wearing its flag, placed where the country is on Earth as seen from above the North Pole; its nodes orbit it as planets coloured by their last test (fast, fair, slow, unreachable, untested), and a ring around the star shows the mix. An arc of light runs from this device to the node in use. Drag to orbit, scroll or pinch to zoom, click a star or planet for its addresses, egress IP and latency, and connect or test from the panel. Nodes whose egress has not been located gather in an "Unlocated" cluster and appear in their country once a test locates them. A list view shows the same nodes grouped by country.
- **Proxy Control**: A power control on the dashboard and in the navigation rail starts and stops the proxy from any page

Windows, macOS, Linux, Android and iOS share the optimized galaxy renderer.
The phone dashboard does not construct a galaxy scene. Camera and route lights
share the same display clock during interaction. Idle views request no animation
frames. Reduced motion uses static direction markers. Background,
minimized and inactive views stop their animation clocks. Backdrops, flag and
planet textures are released with visibility, and label layouts with their
canvas. Native 0.6.5 batches geometry in the independent Rust `galaxy-geometry`
crate; visible lines and textured planets are submitted in GPU batches.
Testing a country draws nothing while its probes wait: in-flight rings and
progress are still, answers are applied in batches, and the catalogue is saved
once per run. A native library exporting `proxy_probe_nodes_v1` runs the probes
as tasks on its shared runtime instead of one blocked isolate per node. See
[resource verification](docs/galaxy-performance.md).
- **Configuration**: Server host, port, session key, and local port settings
- **Optional LAN Access**: Expose the local proxy to trusted LAN devices with a copyable Wi-Fi HTTP proxy link
- **Auto Proxy**: Geo-based routing (CN direct, others proxy)
- **SOCKS5 UDP**: Toggle RFC 1928 UDP relay on the same local proxy port
- **Windows TUN**: Capture device TCP/UDP with runtime process exclusions; ICMP Echo uses the native proxy exit
- **Subscriptions**: Export UDP-aware Clash and Shadowrocket configurations
- **Real-time Logs**: Colored log viewer with level filtering (TRACE/DEBUG/INFO/WARN/ERROR)
- **Desktop Log Files**: Hourly log files with three-day retention and one-click folder access
- **Theme Switching**: 4 color themes (Cyberpunk, Sunset, Ocean, Forest)
- **Dark/Light Mode**: Toggle between dark and light appearance
- **Responsive Layout**: Adapts to phone, tablet, and desktop screens
- **Material 3 Design**: Modern UI with smooth animations

## Supported Platforms

| Platform | Status |
|----------|--------|
| Android | ✅ |
| iOS | ✅ |
| Linux | ✅ |
| macOS | ✅ |
| Windows | ✅ |
| Web | ⚠️ (UI only, no FFI) |

## Desktop window and exit behavior

Closing the window (Windows **×** / Alt-F4, or the macOS red close button)
hides it to the tray while the proxy and TUN continue running. Click the tray
icon to reopen it; macOS also supports reopening from the Dock.

Use the tray menu's **Quit**, or **Cmd-Q** / **Dock > Quit** on macOS, to stop
the services and exit. These quit paths wait for TUN routes and DNS to be
restored before terminating the process.

## Build

### Prerequisites

- [FVM](https://fvm.app/) 4.x
- Visual Studio 2022 with the Desktop development with C++ workload (Windows)
- Rust toolchain from the parent `proxy-everything` repository

Flutter is pinned to 3.47.8 in `.fvmrc`. Do not invoke a globally installed
`flutter` or `dart`; use `fvm flutter` and `fvm dart` so local and CI builds use
the same SDK.

Android builds use Java 17, Gradle 8.14.3, Android Gradle Plugin 8.11.1 and
Kotlin 2.2.20, matching the pinned Flutter SDK's minimum supported toolchain.
The Gradle distribution checksum is pinned in the wrapper configuration.
Build release APKs locally with the existing signing key and increment the
build number before packaging; CI APKs are not distributable.

### Local Development

```bash
fvm install
fvm flutter pub get
fvm flutter run -d windows
```

#### macOS

Public DMGs are Developer ID signed and Apple notarized. Maintainers must
configure [macOS signing credentials](docs/macos-signing.md) before running the
release workflow. The packaging script verifies every bundled binary and
Gatekeeper acceptance before uploading the DMG.

Stage the native artifacts from the parent repository:

```bash
# in the parent proxy-everything repository
bash scripts/macos/stage-ui-native.sh --configuration Release
```

That builds and stages two files into `native/macos/`, both of which the app
needs: `libhttp_proxy.dylib` and `http-proxy-tun-helper`. The helper exists
because macOS requires root to create a utun device and offers no way to elevate
a running app, so TUN mode runs in a separate process started through an
administrator prompt. Without it the TUN switch can only report a missing helper.

The equivalent by hand, if you would rather not use the script:

```bash
# in the parent proxy-everything repository.
# Two commands: `--bin` filters targets across the whole package selection, so
# combining these would skip the proxy-ffi library and leave a stale dylib.
cargo build -p proxy-ffi --release
cargo build -p proxy-client --bin http-proxy-tun-helper --release

# in this repository
mkdir -p native/macos
cp ../proxy-everything/target/release/libhttp_proxy.dylib native/macos/
cp ../proxy-everything/target/release/http-proxy-tun-helper native/macos/
install_name_tool -id "@rpath/libhttp_proxy.dylib" native/macos/libhttp_proxy.dylib
codesign --force --sign - native/macos/libhttp_proxy.dylib
codesign --force --sign - native/macos/http-proxy-tun-helper
```

The `install_name_tool` step is required: without an `@rpath` install name the
bundled app looks for the dylib at its absolute build path and fails to load it.

Then keep CocoaPods for plugin integration and build:

```bash
fvm flutter build macos --release
```

CocoaPods is selected in `pubspec.yaml` for the pinned Flutter SDK. The tracked
`macos/Podfile` defines both `Runner` and `RunnerStore`, so plugin integration is
reproducible without changing the global Flutter configuration.

For the separate sandboxed VPN target, see [Mac App Store development](docs/macos-app-store.md).

The native files are only embedded by the Xcode phase, so re-stage and re-sign
them after each build, matching what CI does:

```bash
APP=build/macos/Build/Products/Release/CipherRelay.app
cp native/macos/libhttp_proxy.dylib "$APP/Contents/Frameworks/"
cp native/macos/http-proxy-tun-helper "$APP/Contents/MacOS/"
codesign --force --sign - "$APP/Contents/Frameworks/libhttp_proxy.dylib"
codesign --force --sign - "$APP/Contents/MacOS/http-proxy-tun-helper"
codesign --force --deep --sign - "$APP"
```

The helper lives in `Contents/MacOS/` rather than `Contents/Frameworks/` because
native code locates it relative to its own executable path.

##### TUN mode on macOS

Start the local proxy first, then use the TUN switch. Enabling it asks for an
administrator password once per session; the app itself stays unprivileged and
keeps serving the local SOCKS5 listener while the authorized helper owns the
utun device and the system routes. Turning the switch off restores the previous
routes and DNS settings, and so does quitting or crashing the app — the helper
notices its control socket closing and cleans up on its own.

System proxy mode configures the primary network service (for example Wi-Fi),
even while a VPN captures Internet routes. HTTP, HTTPS, and SOCKS settings are
restored independently on that same service when the proxy stops. A failure to
apply the requested system proxy is reported as a startup error.

Before requesting administrator access, TUN checks whether another tunnel
already owns Internet routes. A conflict leaves routes, DNS, and the local proxy
unchanged and is reported in the UI. Closing another VPN's window may leave its
background service running. The TUN helper sends its forwarding diagnostics to
the UI Logs tab, and direct relays retain the physical DNS servers captured
before TUN setup changes DNS.

On macOS, the question-mark button next to TUN opens a read-only diagnostic
guide; TUN setup failures open the same guide automatically. It checks the
selected Internet/fake-IP routes, maps each utun socket to its current owning
PID, and displays the executable path without collecting process arguments.
Interface names are reusable, so an active CipherRelay helper is identified as
this app rather than attributed to a previously running VPN.

The guide provides localized step-by-step instructions, copyable route checks,
and application reopen commands. When the current owner is an identified
third-party application, it offers a temporary SIGTERM command matched by its
escaped full executable path rather than a stale PID. The command requests all
running instances of that executable to exit and can interrupt their connections.
A specific client hint appears only after its executable is identified. All commands are copied for manual use; diagnostics never
stop processes or modify routes. Recheck refreshes the evidence and enables
retry only when both route lookups succeed without selecting a utun interface.
Unknown owners and system processes do not receive termination commands.

The TUN bypass picker (the shield button next to the switch) selects applications
to keep out of the tunnel, and works while a session is running: changes are sent
to the helper, which reroutes new connections and closes established ones whose
decision changed so the application reconnects on the new path. The app's own
executable is always bypassed and cannot be deselected.

The list covers processes owned by the current user. Unlike Windows, there are no
executable icons and no dormant installed applications, because macOS keeps icons
inside `.app` bundles and only running processes can be enumerated unprivileged.

#### Windows

The configuration dialog can be opened and edited while connected or starting.
Changes, including imported settings, remain drafts until **Apply configuration**.
Connection changes reconnect the active proxy/TUN with rollback on startup
failure. Changing only process exclusions updates the running policy directly.

**Exclude WeGame games and services** covers WeGame/LOL launcher trees, games
under WeGame/WeGameApps, and independent AntiCheatExpert/SGuard/ACE services.
Existing LOL/WeGame exclusions enable this group on upgrade; switching it off
is remembered. It covers direct TCP, UDP and process-attributed DNS even when
proxy UDP is disabled. A custom game directory with an exited launcher can
still require an explicit executable exclusion. Native 0.6.3 or later is required.

The desktop app requires the Rust `http_proxy` native library. Windows TUN mode
also requires `wintun.dll` and `cipherrelay-updater.exe`; the parent build scripts
stage all three native files. When developing
from the parent repository on Windows, the recommended command builds and
stages the DLL before starting Flutter. Run it from the parent repository root:

```powershell
.\scripts\windows\run-ui.ps1
```

Build the complete Rust workspace and Windows UI together with:

```powershell
.\scripts\windows\build.ps1 -Configuration Release
```

Version 2.0.16 requires native 0.6.14. Downloads, integrity/signature checks,
disk logging, subscription HTTP, blocking process/proxy control, galaxy
computation and desktop app proxies use the shared Rust runtime on supported
platforms. The Windows
updater acknowledges its independent worker before quitting, verifies the
installed version, and retains diagnostics on failure. A Windows installation
with the old broken updater needs one manual installation of this release.
See the parent repository's `docs/rust-ui-runtime.md` for the complete Dart
audit, ABI ownership, measured layout performance and verification commands.

The Windows executable normally runs without administrator privileges. Start
the local proxy first, then use the top-level TUN switch; only that action
requests UAC and relaunches the same GUI elevated without a terminal window.
The outgoing process waits for its local listener to stop, drains tray updates,
releases the native tray, and flushes logs before exiting. Keeping a nativeapi
0.5.2 tray alive until Windows process shutdown can crash in `cnativeapi.dll`
(`0xc0000005`) and delay the elevated replacement while Windows reports the crash.
Cleanup has an eight-second budget below the replacement's ten-second wait.
A timeout keeps the window open and cannot cause a later exit. If tray teardown
has begun, the window's close button retries cleanup and exit, while minimizing
keeps the window reachable instead of hiding behind an unavailable tray icon.
The switch reports enabled only after Wintun and route setup are ready. The TUN
process picker is available before and during a connection. Native code protects
the resolved remote proxy routes and always excludes the UI executable itself
to prevent a capture loop. The picker displays Windows executable icons and
expandable launcher/child-process trees; choosing a parent application bypasses
all descendants without persisting volatile child PIDs.

### CI and releases

Code changes to `main` or `dev` run analysis, formatting, widget and packaging tests and a Windows bundle check.
The native repository runs Flutter integration tests with its newly built DLL.
A manual Android compile check builds ABI splits without uploading unsigned artifacts.

After increasing the app version and build number, dispatch `build.yaml` on `main` with the matching tag and a published native version.

```bash
gh workflow run build.yaml --ref main -f lib_version=0.7.0 -f create_release=true -f release_tag=v2.1.0
```

`scripts/stage_native_release.py` verifies every selected archive against the manifest, SHA256SUMS and its embedded build commit.
Desktop jobs fetch only their own inputs. The workflow publishes a notarized universal DMG, Windows x64 installer and ZIP, Linux x64 archive, three signed Android splits and the signed update manifest.
