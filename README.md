# Mirascope and MiraStore

**Mirascope** is the team app. **MiraStore** is the private development app with the Swift compiler, SDK, project picker, pairing and update controls. These builds retain the original Team and Team Installer bundle IDs within each signing team. Upgrading the installer in place preserves its container and Keychain identity. The standalone Team Builder is optional for reproducing the original experiment.

MiraStore can compile two local projects. Mirascope produces an update for the matching experiment ID. Scene Cards is a small writing app with a different ID and an unsigned export only. A new mini app needs its own provisioning and an approved installation path for each recipient. Nothing in these projects installs code on another device.

## Two-way development on the Duo

Only the private Personal Team pair includes development tools in Mirascope. The normal Team target does not contain the compiler, local installer or developer controls. A signed-out launch shows just the meadow and the Google sign-in button centered in the physical window, including the space under the system rail. Development controls require a signed-in session in the private Mirascope build.

| To rebuild | Open |
| --- | --- |
| MiraStore | Mirascope → account menu → Profile → Develop MiraStore |
| Mirascope | MiraStore → Mirascope |

1. Use **Edit Swift source** to edit an existing source file. Save persists a local override in the host. **Load bundled source** restores the editor contents and **Save** applies them. Keep a separate backup of edits. There is no Git synchronization between the two sandboxes.
2. Enter a build number higher than the installed target and tap **Build on this iPhone**. Keep the app in the foreground. The output contains the updated Swift sources, both sets of templates, the pinned compiler, SDK, native library and artwork. Neither app embeds a recursive copy of the other. Updating the compiler, Rust library, assets or provisioning inputs still requires a new bootstrap.
3. Review the destination, version and SHA-256. Each host accepts only the opposite bundle ID under its own test prefix. Editing the source or version clears the selection. The build is unsigned until the separate authentication step succeeds.
4. Each host needs its own device pairing and independently sealed signing identity. Do not copy a pairing record or a plaintext key between apps. **Check installed build** must reach the developer service. Only after reviewing the source, authenticate with **Sign on this iPhone** and use the installation button. Confirm the new version, launch it and check the saved state before replacing the other app. Keep the Mac recovery path until both directions have passed on the phone.

### Reproduce the private pair

Use the original `TEAM_PERSONAL_ID` and `TEAM_TEST_SUFFIX` environment values, the pinned XTool checkout, prepared SDK and iOS Rust target. The staging script reads the original Xcode-signed Team.app and Installer.app under `.build/MiraDuo` and `.build/installer-product` respectively. Both must have matching development certificates and the expected application identifiers. Keep these builds and their contents private.

```sh
Scripts/build-companions.sh
Scripts/check-companions.sh
Scripts/test-companion-signing.sh
```

The second command uses the host Swift compiler and linker with the mobile SDK. The third exercises package validation, signing and strict nested signature verification with disposable local test identities. For phone-built revision 15 archives, put the paths of the checksum-verified unsigned IPAs in `.build/duo-MiraStore-ipa` and `.build/duo-Mirascope-ipa`, one per file, then run `COMPANION_PHONE=1 Scripts/test-companion-signing.sh`. Test signatures cannot authorize installation on iOS.

## Native workspace

Home reveals a single right-anchored meadow across the Duo cover and unfolded display. Other screens use the Mirascope website’s paper grain from Brand/PaperGrain.svg. The account menu stays available in every signed-in tab, including open conversations. On the Duo cover and in landscape, SwiftUI places the profile button in the native action rail when built with the iOS 27.3 SDK, including MiraStore’s private SDK. Portrait keeps it at the leading edge, clear of the status area. Chat uses a navigation stack on a phone or closed cover. Open portrait uses a collapsible list with a leading-edge reveal gesture. Landscape keeps the list visible. The screen reducer uses both display dimensions, so the keyboard does not turn a portrait conversation into columns. Native scroll-edge effects let content pass under search, the header and the composer. Mira owns one local conversation per workspace identity. Its transcripts and ChatGPT credentials stay out of team sync. The development accounts have no access to another workspace.

The sign-in screen keeps the same wordmark arrangement as Home. The Worker checks the verified Google email and Workspace domain. It creates a private pending record on the first sign-in and keeps the user out of the shared directory until they confirm a display name and choose their Google photo or initials. Later sign-ins retain the confirmed profile.

The Swift client keeps pending messages on disk before transmission. View state, messages and outbox entries are scoped to the signed-in session. The workspace uses Google identity tokens for verified mirascope.com accounts when an iOS client is configured. A separately authorized ChatGPT plan provides inference directly from the phone. The local commands `/status`, `/files`, `/workspace` and `/time` work without inference. The paperclip adds up to four protected local file copies (8 MB each). In Chat, files are private annotations on the sender’s device. The server receives the message text only. In Mira, sending files alone lists them locally. Long-press a sent local file and choose **Attach to Mira** to reuse its reference. Sending a prompt with files asks before including their contents in that ChatGPT request. Retrying a failed request resubmits the same files. Prior file bytes are not included in later turns. The editor stores bold, italic, strike and code as inline Markdown. A model request interrupted by termination needs a manual retry. This build supports text, not voice or autonomous control of other apps.

### Mira conversations

The Mira tab has one private, device-local conversation per account. Long-press a bubble to react, reply or copy. The initial send window lasts 2.1 seconds and pauses when the message menu opens. During that window you can edit or undo. Once the turn starts you can stop it. An adjacent reply connects directly to the preceding bubble. Replies to earlier messages include a preview. Tap either connector or preview to follow the thread. Sending during a work run cancels the old turn, preserves its last checkpoint and links the old card to the steering message. The new turn receives the prior work summary and recent tool steps. Already committed changes stay committed.

A decision on the connected ChatGPT plan selects silence, a reaction, a short reply or a work card. Only short replies show typing dots. The decision and subsequent work use the same model and can consume separate plan requests. Code blocks and long answers go into work details. Swift owns the transcript, approvals, network requests and filesystem. The bundled Pi 1.0.3 agent loop runs in JavaScriptCore and sequences engineering tool calls. Regenerate the bundle with `python3 Tools/Pi/build.py /path/to/@earendil-works/pi-agent-core` with pi-ai 1.0.3 installed alongside it and Cloud dependencies installed.

Before connecting GitHub, use `/workspace` for a fully local Pi and Git check. Personal Team builds seed a private, flat Git checkout from the bundled Mirascope Swift sources on first use. The ordinary simulator target starts with a README. Git status and filenames are available to the engineering model. Sharing a source excerpt and saving a replacement file each require explicit approval in the work detail view. The checkout is separate from the installed binaries, MiraStore overrides and any remote repository. The current tools do not run shell commands, control other apps, or deploy builds. An interrupted turn needs review before retrying.

### Mira’s GitHub identity on the Duo

In **Mira → … → GitHub**, choose **Create Mira’s GitHub App** and **Continue to GitHub**. An authorized Mirascope organization member confirms a private GitHub App registration in the system browser. Return to Mirascope, choose **Install on Mirascope/team**, select **Only select repositories** and choose **team**. Return and tap **Verify and connect**. No personal access token or Mac Keychain export is required.

The phone exchanges a single-use registration code directly with GitHub. Only the app ID, owner, slug and signing key are saved in a device-only Keychain item scoped to the signed-in workspace account. The native adapter requests short-lived installation tokens restricted to team with Contents and Pull requests write permissions. Tokens stay in memory. The agent has tools for operations and cannot retrieve credentials. The device must be unlocked to read the signing key. Use **Manage app on GitHub** to revoke an old key or remove the registration, then **Remove key from Duo** to forget it locally. If the device is lost, revoke the key in the organization’s GitHub App settings.

Once connected, `/workspace` shows the GitHub snapshot. Mira reads the main branch tree and fetches individual text files on demand. Before caching a file on the Duo, Mira verifies its contents against the Git blob ID in the tree. This repository uses SHA-256. Mira also supports SHA-1. Cached files and staged edits are protected on the device. Refresh preserves staged work on its original base. This is an API-backed checkout separate from MiraStore’s build overrides. It does not synchronize existing offline edits or deploy a new app. Source excerpts require approval before being sent to the model. The model can see file paths and pull request titles.

Use **Browse source** or ask Mira to propose an edit. Review staged files before publishing a new `codex/duo-…` branch and pull request. An interrupted publication can be retried with the same branch. Merging requires a separate review and approval against the same head SHA, subject to GitHub’s repository rules. Review binary and large changes on GitHub. The Duo never pushes directly to main.


### Shared client checks

Mirascope follows the system appearance by default. The Profile picker saves System, Light or Dark on the device. The shared geometry contract defines matching day and night colors for paper, text, message bubbles, file chips and the sky. Both appearances use the same meadow crop. The moon and stars move with the illustration.

Signed-in Home greets the user by first name when available. It refreshes every minute using the device calendar and time zone. Morning starts at 5 a.m., afternoon at noon and evening at 5 p.m. Signed-out Home keeps only the sign-in button. The appearance tests check time-zone changes, greeting boundaries and text contrast for both palettes.

On the folded Duo, Home uses the same leading gutter as Chat and Mira when the profile is in the side rail. Home stays centered when unfolded. MiraStore aligns its wordmark with the outside edge of the project group. Chat and Mira use leading titles on the cover and in landscape. Centered empty states compensate for the side rail only in unfolded landscape. Sheets use their own presentation width. The conversation avatar and name stay pinned while scrolling. The cover lifts the conversation header by 12 points.

The [Reflex approach](https://shopify.engineering/reflex) drives a Foundation-only screen state machine through JSON actions. The application uses the same reducer as the headless runner. Each line returned by the runner includes the visible screen state and currently available actions. Run the same fixtures with a future client by passing its executable after `Scripts/reflex.py`. The geometry contract defines widths, spacing, minimum targets, palette, tab order and message limits. Edit `Contracts/geometry.json` and run `python3 Scripts/generate-geometry.py` to regenerate Swift constants.

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.3.app/Contents/Developer
python3 Scripts/generate-geometry.py --check
python3 Scripts/reflex.py
swift test
# Supply a booted Duo simulator UUID to exercise the actual keyboard and picker.
python3 Scripts/editor-ui.py "$SIMULATOR_UDID"
```

The editor UI suite also drives an isolated 48-message fixture and a scaled portrait layout. Debug launch argument `--layout-fixture` skips account restoration and networking for these checks. Add `--signed-out` to inspect sign-in screens without revoking a session. Relaunch normally to leave the fixture. The debug build accepts `--check-screens` for app-only screenshots under Application Support. Verify that `check-done.txt` and each capture are newer than the start of the run. Use Device Hub’s Open and Rotate controls to check the actual portrait and landscape safe areas. `--test-roundtrip` is limited to the reserved dev-duo and dev-simulator identities. It checks two-way delivery, then runs a separate local tool session and reopens its journal. Use these flags only on test accounts. A normal launch has no scripted interactions. The temporary `--keep-awake` hold is available only in Debug and expires after an hour or when the process exits.

### Cloudflare

The `duo` stage is an isolated development environment. Its Alchemy state lives locally under `Cloud/.alchemy`. Retain it on the deployment host. The Worker server uses Effect, Drizzle, D1, and one Durable Object for the small team workspace. Its socket sends invalidations to chat members. Clients pull an authenticated snapshot of their directory and rooms along with up to 100 changes after their cursor. Effect EventJournal entries identify and timestamp the commits. D1 sequences order them. Retries reuse a client message UUID. Conflicting reuse is rejected. The native wire protocol is JSON over HTTPS and WebSockets.

```sh
cd Cloud
bun install --frozen-lockfile
bun run check
bun run test
bunx alchemy plan --stage duo
```

The local suite runs isolated workerd and D1 instances. Use Node 26 for its WebSocket client. Configure Alchemy's Cloudflare provider for the Mirascope account. For Google sign-in, register an iOS OAuth client for the exact installed bundle ID, supply its public `GOOGLE_CLIENT_ID` to the Alchemy deployment environment, then run `bunx alchemy deploy --stage duo --yes` after reviewing the plan. The app gets that ID from `/v1/config`. This iOS client uses PKCE and a reverse-client-ID callback. It needs no client secret. The team ID and bundle ID change on the paid build, so verify the OAuth registration again before switching. Keep private dev credentials out of the repository. `Cloud/scripts/duo-session.mjs` creates temporary fixture files in the ignored build directory and does not upload them. Applying its SQL rotates the two dev identities. Do not use that script on a production database.

## Artwork

Run `swift Scripts/render-brand.swift` from the repository root to regenerate the iOS icon catalogs and the MiraStore wordmark. The original Mirascope lockup, frog and handwriting font come from the Mirascope website. See `.build/Brand.png` for a preview. Xcode compiles the two catalogs separately. MiraStore bundles a precompiled copy of Mirascope’s catalog and icon metadata so an update built on the phone retains its artwork.

## Original update experiment

The first experiment asks whether an iPhone can rebuild a native SwiftUI app and preserve a conversation across the update. Keep the Mac available until the phone independently produces, signs, installs and launches a working replacement.

## Device verification · December 17, 2026

Both apps received an in-place update to Xcode-signed private build 14 with the embedded iOS 27.3 SDK. On the Duo, MiraStore compiled Mirascope and Mirascope compiled MiraStore. Both unsigned build 15 packages passed local review and matched their on-device SHA-256 receipts. Both executables report SDK 27.3 and both packages carry the matching runtime fingerprint. The phone-built Mirascope executable imports SwiftUI’s `ToolbarContent.axisBehavior` and `ToolbarItemAxisBehavior.verticalPreferred`.

The Duo compiled and signed a separate Mirascope build 15 with an untrusted disposable identity in MiraStore. The Mac verified the retrieved IPA’s team entitlement, SDK, app signature and nested compiler signature. The rehearsal package was never installed. Both normal Xcode-signed apps were restored in place and launched. The paired Bonjour service matched the saved identity and advertised the default port. Direct mode still reset during the handshake. The company registration was processing when checked. Real Apple signing on the phone, installation, relaunch and renewal remain unverified.

To reproduce the signing rehearsal, set `MIRA_SIGNING_REHEARSAL=1` for one invocation of `Scripts/build-companions.sh` with the Personal Team test environment. Install the resulting temporary MiraStore host and launch it with `--build-local`. The test creates a synthetic identity on the Mac, compiles and signs the app on the phone and saves the test output in protected `Library/Application Support/rehearsal.ipa`. It never enables the installation button for this output. Retrieve the archive for verification, then rebuild without the variable and restore the normal host. The synthetic identity is excluded from the source kit.

## Earlier device verification · December 16, 2026

The Duo runs the signed Personal Team development build 8 and the combined MiraStore. The build 6 update retained four synced messages with an empty outbox. Portrait and landscape device captures show the new gray grain, shared header, and left-anchored panorama. The cover layout and keyboard, draft, file confirmation, and tap-away flows were tested in the Duo simulator. An authenticated Duo client and a simulator exchanged messages over the deployed Worker and reopened local agent tool sessions. A second in-place update retained all three messages and the same pairing. Mirascope’s Home, menu, profile, list, split thread and Agent views were inspected in device captures. The standard launch leaves Auto-Lock alone.

MiraStore compiled revision I (build 9) on the Duo. The arm64 archive’s checksum matched the receipt and its compiled catalog matched the source catalog. The installed build remains Xcode-signed build 8. For the cover and landscape check, over 99.9% of 1,512,000 sampled artwork pixels matched at the right edge of the unfolded image. The test excluded controls.

MiraStore previously compiled revision G (build 7) on the Duo. The unsigned archive’s SHA-256 matched the phone’s receipt, and its asset catalog matched the compiled source catalog byte for byte. This build was not signed or installed by the phone.

Earlier, MiraStore compiled revision E (build 5) on the Duo. The resulting unsigned archive has an arm64 executable, the original Personal Team bundle ID, and the exact source catalog with both meadow orientations. Its SHA-256 matched the on-device build log. Disposable-certificate tests verified packaging and code signatures on the Mac. The Duo has not signed or installed that E archive. Google iOS client registration, ChatGPT authorization and an actual model turn remain external verification steps.

## Initial checkpoint result · December 16, 2026

Team A ran on the Duo with Xcode 27.3 and a Personal Team profile. Team Builder on the Duo edited the bundled Swift source, compiled and linked a native arm64 executable, and produced an unsigned build 2 IPA. The Mac signed that artifact with A’s identity and installed it over A. Build B restored A’s checkpoint, and a second launch retained the same session, task and single result. This tested a private development build. The Mac still handled signing and installation. On-device signing, independent installation and live voice remain unverified.

## What the experiment proves

| Check | Evidence needed |
| --- | --- |
| Persistence | Build A saves a checkpoint. B reopens the same conversation ID and task ID, records one result, and retains it after a second launch. |
| Compilation | MiraStore edits the revision in the bundled Swift source and emits an arm64 IPA on the iPhone. Save the compiler log and exported IPA. |
| Installation | An authorized signer on the phone signs and updates the original bundle using the same team and app ID. B shows the message saved in A. |
| Voice | A phone-local runtime completes a two-way WebRTC exchange using the owner’s ChatGPT plan. Test interruption and recovery separately. |

The original checkpoint remains in the app container. The profile shows its recovery status. MiraStore stays available if a Mirascope update fails to launch. Compilation produces an unsigned archive. Signing requires separate approval. Keep the SDK, compiler binaries, provisioning profiles and any signing credentials out of source control and distribution builds.

## Local checks

Run from the repository root on an Apple silicon Mac with Xcode.

```sh
swift test
Scripts/verify-update.sh
```

The simulator check creates and removes a temporary iPhone 17 simulator. It edits a temporary source copy, installs A and B without uninstalling, compares the persisted JSON and saves screenshots under `.build/check-update`. The Swift tests cover save failures, corrupt storage, duplicate IDs, approval state, completion and interrupted operations. The journal is a single-writer prototype. A tool interrupted after starting is flagged for review so recovery can check its external outcome before retrying.

## Prepare the private compiler

MiraStore and the private Mirascope workbench use the iOS 27.3 frameworks, SDK headers and link stubs. The [XTool Mobile](https://github.com/hazerbvisor/xtool-ipadOS-port) compiler engine is pinned to its existing Swift 6.3.2 generation. This is a compatibility build. It does not implement Swift 6.4 language features.

Use Xcode 27.3 for the current SDK and keep the iOS 26.5 SDK for the matching Swift core interface. Set `MIRA_COMPAT_DEVELOPER` to the older Xcode Developer folder if it is outside /Applications/Xcode.app. For a fresh setup verify the [Swift.org 6.3.2](https://www.swift.org/install/macos/) macOS installer with `pkgutil --check-signature`, extract it with `pkgutil --expand-full`, and set `SWIFT_TOOLCHAIN` to the extracted Payload directory containing usr/bin/swiftc. This workspace can reuse the existing Swift.org shims, Clang headers and checksum-pinned prebuilt Swift module.

```sh
# Only on a fresh checkout
git clone --no-checkout --filter=blob:none https://github.com/hazerbvisor/xtool-ipadOS-port.git .build/xtool
git -C .build/xtool checkout a75d464e0d5e80d47c9086bc243d527d5e0c2b9c

DEVELOPER_DIR=/Applications/Xcode-27.3.app/Contents/Developer Scripts/prepare-sdk.sh
DEVELOPER_DIR=/Applications/Xcode-27.3.app/Contents/Developer Scripts/build-companions.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer Scripts/check-companions.sh
```

Preparation works in a fresh staging directory and replaces Runtime.tar only after compiling a native SwiftUI toolbar probe. The staging script removes the unsupported arm64e.x1 variant from ordinary arm64e interfaces and TAPI target lists. It omits the three State macro overloads that require a macOS plug-in. This keeps SwiftUI’s public State property wrapper available to on-device projects. The installed Xcode SDKs are untouched. Each host checks the bundled archive fingerprint and SDK selection before reusing its extracted copy. An interrupted extraction is retried on the next build.

The compiler staging script checks the pinned revision and engine checksum. The host preflight uses the packaged SDK and the Mac linker. The Duo uses its embedded Swift frontend and LLD. To check a retrieved phone-built IPA run `python3 Scripts/check-mobile-sdk.py /path/to/local.ipa`. This reads the linked iOS SDK version and checks the Mirascope executable for both native action-rail symbols. An unsigned build still needs separate developer signing and installation.

For the original standalone Builder, use `python3 Scripts/stage-builder.py .build/xtool` and `Scripts/preflight.sh` with SWIFT_TOOLCHAIN set. Set MIRASTORE_APP to a built Installer.app directory for the original MiraStore templates or MIRASTORE_SCENES=1 for Scene Cards.

## Physical test with the original standalone builder

For the two-app setup, use only the `team` command here to seed Mirascope on a new device. Then follow the MiraStore bootstrap below. Leave existing build B installations in place.

Use the hardware UDID shown by Xcode for the intended, trusted development device. Confirm Developer Mode and unlock it. Wait for Apple to finish [processing the registered device](https://developer.apple.com/help/account/reference/device-registration-updates). These commands use automatic provisioning and require an existing registration. They install only the two experiment bundle IDs and leave existing app data in place.

```sh
Scripts/device.sh "$UDID" team
Scripts/device.sh "$UDID" builder
```

The first command seeds an empty development install with a checkpoint. It leaves an existing checkpoint alone. The second launches a local build of C. To repeat the original A-to-B test, enter B in Team Builder and start a new build. Keep Builder in the foreground and inspect the status or its Documents folder for `last-build.txt` and the per-build logs. To isolate phone-only compilation, disconnect the cable and repeat with a fresh revision. Export the unsigned IPA. For the independent install check, use a signer that preserves `com.mirascope.team.experiment` and the original application identifier. Never delete A to fix an installation error. A fresh install would invalidate the persistence check.

### Temporary Personal Team test

If the company registration is still processing, use the same signed-in Xcode account’s Personal Team in a separate shell. Set `TEAM_PERSONAL_ID` to the ten-character Personal Team ID, set `TEAM_TEST_SUFFIX` to a unique lowercase alphanumeric suffix (2–20 characters), and leave `TEAM_PROFILE` unset. Use the same values for every step. With these settings, the default Xcode mode requests registration on the Personal Team. The two apps have separate identifiers under `com.mirascope.team.duotest.<suffix>`. Builder derives the matching experiment identifier for B. Personal and company installations have independent containers. Never switch teams between A and B when testing recovery.

Apple limits [free development profiles](https://developer.apple.com/help/account/basics/about-your-developer-account/) to seven days. Use `DEVELOPER_DIR` to select a newer Xcode for device operations while preserving the SDK used by the private builder.

### Verify the checkpoint on the phone

With Xcode device services available, capture A after saving the message. Use the printed run directory name for the two later checks. The script reads only Team’s journal from the app container. It keeps the copies in the ignored build directory and omits the message from its output.

```sh
Scripts/capture-checkpoint.sh "$UDID" A
# After installing and opening B, set RUN to the run.XXXXXX name printed above.
Scripts/capture-checkpoint.sh "$UDID" B "$RUN"
# Close and reopen B before the final check.
Scripts/capture-checkpoint.sh "$UDID" reopened "$RUN"
```

### USB fallback when Xcode cannot mount the developer disk image

Generate and install an iOS development profile covering the Duo, the Mac's signing certificate and both app identifiers. For this private experiment a Mirascope wildcard profile scoped to the Duo works for both targets. Set `TEAM_PROFILE` to the installed profile name. The check mode builds and verifies without transferring anything. USB mode repeats those checks, then uses the paired phone's installation service via `uv` and pymobiledevice3. A successful signature alone cannot confirm device eligibility.

```sh
export TEAM_PROFILE="Team Duo Development 2026"
Scripts/device.sh "$UDID" team check
Scripts/device.sh "$UDID" builder check
Scripts/device.sh "$UDID" team usb
Scripts/device.sh "$UDID" builder usb
```

Open Mirascope manually, enter a message and tap **Save checkpoint**. Open Team Builder, set the revision to B and tap **Build Mirascope on this iPhone**. Keep the phone unlocked and Builder foregrounded. Check the output in Files under On My iPhone → Team Builder. The USB route does not start the apps or prove that the compiler runs.

### Mac signing diagnostic

The preflight now applies Builder's revision B edit to the staged templates. After a Team check has produced a signed build A, run `Scripts/sign-rehearsal.sh /absolute/path/to/Team-unsigned.ipa` on the trusted preflight output. It checks the archive, signs a local copy with A's identity and profile and compares entitlements. It never installs the result and cannot establish phone-only signing. The signing key stays in the Mac keychain.

## Build C on the Duo with MiraStore

The initial test installed Team Builder and Team Installer alongside build B. The Duo reported a completed unsigned build C and its SHA-256. The new signer passed a Mac test with a disposable certificate, and the tunnel passed a local encrypted packet test. The real phone must still accept the signature and authorize the install. This prototype changes a revision in a fixed Swift project. It cannot provision or renew its own profile.

### One-time bootstrap

Use the same Personal Team variables, signed Team A build and suffix as before. The installer build uses Rust with the `aarch64-apple-ios` target and Xcode device support. The test uses Homebrew OpenSSL and a copy of an unsigned Team Builder archive.

```sh
Scripts/test-installer.sh "$UNSIGNED_IPA"
Scripts/build-installer.sh
xcrun devicectl device install app --device "$UDID" .build/installer-product/Build/Products/Debug-iphoneos/Installer.app
```

MiraStore contains Mirascope’s public certificate, issuer and original provisioning profile. On first launch it creates a device-bound wrapping key. A one-time transfer of the matching private development identity requires the owner's explicit permission. Only a sealed identity addressed to that phone may be imported. Keep all private material out of Files, source control and logs. The installer requires local authentication to sign.

### Test the direct connection first

Xcode rejected the Network Extensions capability for the Personal Team when we requested the packet tunnel entitlement on the existing installer ID. An embedded VPN would need [Apple's Network Extensions capability](https://developer.apple.com/documentation/xcode/configuring-network-extensions/). Apple also describes [limitations on reinjecting packets](https://developer.apple.com/documentation/technotes/tn3120-expected-use-cases-for-network-extension-packet-tunnel-providers). A different signing team alone cannot establish that the tunnel would work.

Direct mode looks for a Bonjour pairing service resolving to an address assigned to this phone, including IPv6. If discovery times out, it tries the usual port 49152 on the phone itself. Both sockets bind to the current local Wi-Fi IPv4 address and connect to that same address. Direct mode never starts WireGuard or switches to another route on failure. The phone may still reject these connections.

1. With Wi-Fi and Developer Mode enabled, open MiraStore. Leave **Direct** selected. This check can run before signing identity setup.
2. To authorize the local helper, tap **Pair this iPhone** and allow Local Network. In Settings → Privacy & Security → Developer Mode choose MiraStore if offered. Read the PIN in MiraStore and enter it only in Apple's pairing dialog. Stop if a different device or host appears.
3. Return to MiraStore and tap **Check installed build**. Expect **Direct · Connected. Mirascope build 2 is installed.** That verifies read access to the installation service. It does not establish the ability to update Team. If an error appears, record the stage and error only. Never share the PIN or pairing record.

On December 16, the Personal Team installer on the Duo saved a pairing and retained it across installer updates. A Direct check hit the Swift worker’s stack guard while entering the native service code. Moving that work to a dedicated scoped thread stopped the crash. The connection subsequently reset during the initial pairing service handshake, before saved pairing verification or app lookup. No on-device install was attempted. The debug Personal Team installer accepts `--check-direct` to run only that read-only lookup. Its protected `Library/Application Support/direct-status.txt` contains a fixed milestone, a sanitized failure category or the verified Team build number.

### If pairing appears to hang

The pairing host runs before the tunnel. A VPN cannot fix a stalled PIN exchange. On the Duo, connect to Wi-Fi and leave Settings open at Privacy & Security → Developer Mode. Switch to Installer, tap **Pair this iPhone**, and allow Local Network if prompted. When the app says to open Settings, return to that page and scroll down to **Pair with MiraStore**. After selecting it, switch to Installer for the six-digit PIN. Enter it in Settings on the same phone only.

The helper shows separate stages for Bonjour publication, a connection from Settings, and PIN entry. It accepts only local peers on addresses assigned to the device. It cancels if iOS ends its background time. Retry from the Developer Mode page after a timeout. If Bonjour fails, check Privacy & Security → Local Network → MiraStore. The last stage is stored in the helper’s protected `Library/Application Support/pair-status.txt`. This file excludes the PIN, network addresses, and pairing record.

### MiraStore with embedded tunnel

The company build is **MiraStore**. Its app ID is `com.mirascope.team.installer` and the extension is `com.mirascope.team.installer.tunnel`. The extension is inside the installer so replacing Team itself leaves the installer running. This experimental build needs no WireGuard app. The Personal Team installer remains separate. Each installer has its own Keychain items and pairing.

From the repository root, use Xcode 27.3 and the Rust iOS target. An existing signed company Team build supplies public signing material for the offline check. The check verifies the embedded extension metadata and arm64 executables without requesting Apple profiles.

```sh
export DEVELOPER_DIR=/Applications/Xcode-27.3.app/Contents/Developer
unset TEAM_PERSONAL_ID TEAM_TEST_SUFFIX TEAM_PROFILE
Scripts/embedded-installer.sh check
```

Once Apple enables this phone for Mirascope, connect and unlock it. The following commands use Xcode automatic signing. The first command verifies profiles and signatures for the target phone without installing anything. The second installs only the company installer and launches it. Neither command registers a device, copies a private key, nor starts a VPN.

```sh
Scripts/embedded-installer.sh sign "$UDID"
Scripts/embedded-installer.sh install "$UDID"
```

For paid-team signing, choose **Create certificate request on this iPhone** in the company installer. It generates a dedicated RSA key, encrypts it to a Secure Enclave wrapping key and saves the sealed identity in the device-only Keychain. Only share the public certificate request with Apple. Use it to issue an Apple Development certificate, then create a development profile for `com.mirascope.team.experiment` that includes that certificate and the Duo. Import the profile in MiraStore. The profile must match the phone, team, target, expiry and key. MiraStore checks the certificate against the bundled developer issuer and requires local authentication to sign. The profile parser reads metadata. iOS verifies Apple's profile signature at installation. The paid build ignores external sealed-key imports. This enrollment flow has passed offline compilation and a disposable request test. It still needs a live Apple-issued certificate and profile.

The company test uses a separate copy of Mirascope with ID `com.mirascope.team.experiment`. Seed a fresh checkpoint in the company build and generate a matching archive in MiraStore. Do not reuse the Personal Team build C archive or expect its saved session in another app ID. For a connection check, pair the helper and select **Built-in** → **Start local tunnel**. iOS requires approval and can disconnect another VPN. The extension requests only the single IPv4 peer `10.77.0.1/32`, leaves DNS alone, and reflects only complete TCP packets from the local interface to that peer. It stops on sleep or after ten minutes. Use **Check installed build** to verify developer service access, then **Stop local tunnel**. Remove the MiraStore VPN configuration if finished testing and restore any previous VPN.

The embedded tunnel passed an unsigned device build and local packet tests. On-phone acceptance, pairing and installation remain unverified. Apple lists packet reinjection as an unsupported use of packet tunnel providers in [TN3120](https://developer.apple.com/documentation/technotes/tn3120-expected-use-cases-for-network-extension-packet-tunnel-providers). Keep this experiment separate from the distributed chat app.

### Optional WireGuard fallback

Select **WireGuard** only if you choose to test a separate local tunnel. With the owner's permission, install [WireGuard](https://apps.apple.com/app/id1441195209) and use **Create local WireGuard configuration**. Import `TeamLocal.conf` from On My iPhone → MiraStore in WireGuard. Approve the VPN prompt on the Duo. Remove the setup file using the button in MiraStore. The tunnel routes only `10.77.0.1/32` to a listener on this phone and can displace an existing VPN. Turn it off after the test. Return to MiraStore and tap **Check installed build** before signing.

### Disconnected test

1. Disconnect the Mac. In MiraStore, choose **Mirascope** and revision C. Tap **Build on this iPhone** and keep it in the foreground.
2. Review build 3 under **Mirascope update**. MiraStore checks the archive against the compiler’s SHA-256. To use an earlier archive, tap **Open saved build** and select your own unsigned IPA.
3. Tap **Sign on this iPhone**, approve locally, then **Install Mirascope build 3**. Keep the original app installed. Check for a verified installation receipt.
4. Open Mirascope twice. Confirm the C badge, original message, session prefix and single result from B. If using the optional tunnel, disable it and restore any previous VPN.
5. Optionally reconnect for read-only verification. Run `Scripts/verify-duo-update.sh "$UDID" "$RUN"` with the original checkpoint run name. It checks the installed version, archive, build log, installer receipt and unchanged checkpoint. The receipt is local evidence, not independent attestation of how the app was installed.

## Voice diagnostic

```sh
node Scripts/voice-probe.cjs
npm install --prefix .build/voice --ignore-scripts --no-audit --no-fund @roamhq/wrtc@0.10.0
NODE_PATH="$PWD/.build/voice/node_modules" node Scripts/voice-probe.cjs --live
```

The default probe reads the installed Codex app server’s plan and voice catalog. The live option uses an ephemeral, read-only Mac session with the existing ChatGPT Pro login and consumes plan usage. A fixed local audio fixture is the input. The probe checks the WebRTC remote track for non-silent frames without recording the user or storing the reply. This does not verify the words spoken or demonstrate iOS authentication. Do not forward the Mac’s tokens to the phone or use the owner’s personal plan as a team-wide credential. The [plan usage preview](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) excludes audio input, so this diagnostic is specific to the experimental Codex app server.
