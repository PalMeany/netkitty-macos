# netkitty-macos

## NetKitty repositories

NetKitty is a free SSH client and terminal with an end-to-end encrypted vault and sync: SSH, SFTP,
port forwarding, Telnet, serial and Mosh, with every feature free.

| Repository | What it is |
| --- | --- |
| [netkitty-core](https://github.com/PalMeany/netkitty-core) | Shared Rust core: crypto, vault, sync, SSH/SFTP; UniFFI and WASM bindings |
| [netkitty-macos](https://github.com/PalMeany/netkitty-macos) | Native macOS app (SwiftUI + AppKit) |
| [netkitty-windows](https://github.com/PalMeany/netkitty-windows) | Native Windows app (WinUI 3, .NET 10) |

The clients build the core from source. Clone the repositories side by side:

```sh
git clone https://github.com/PalMeany/netkitty-core
git clone https://github.com/PalMeany/netkitty-macos     # or netkitty-windows
```

Each client pins the core commit it was built and tested against in `CORE_COMMIT`;
check that commit out in `netkitty-core` (`git -C netkitty-core checkout $(cat netkitty-macos/CORE_COMMIT)`).

## Quick build

Needs macOS with Xcode (Swift toolchain included) and rustup.

```sh
git -C ../netkitty-core checkout "$(cat CORE_COMMIT)"
scripts/build-core.sh          # builds the Rust core into Vendor/
xcodebuild build -project NetKitty.xcodeproj -scheme NetKitty -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath ~/Library/Developer/NetKittyBuild \
  -skipPackagePluginValidation -skipMacroValidation
```

or open `NetKitty.xcodeproj` in Xcode and press Run after `scripts/build-core.sh`.
Details, signing and tests follow below.


The native NetKitty app for macOS. SwiftUI and AppKit on top of netkitty-core.

See the [NetKitty architecture](https://github.com/PalMeany/netkitty-core/blob/main/docs/ARCHITECTURE.md) for how this repository fits in.

All SSH, SFTP, forwarding, crypto, storage and sync live in `netkitty-core` and reach Swift
through UniFFI. This repository holds the UI, the Keychain store and the terminal glue.

## Layout

| Path | What it is |
| --- | --- |
| `NetKitty/` | The views, the app delegate, and everything that needs AppKit or SwiftTerm |
| `NetKittyLogic/` | Models and flows. It may not import SwiftUI, AppKit or SwiftTerm |
| `NetKittyTests/` | Logic tests. They run with no app |
| `NetKittyIntegrationTests/` | The same models through the real FFI, against real servers. No app either |
| `NetKittyUITests/` | The XCUITest suite. See the warning below |
| `Vendor/` | Core artifacts from `scripts/build-core.sh`. Never committed |

The Xcode project compiles `NetKittyLogic/` into the app. `Package.swift` compiles the same
folder into a library, and that library is what the tests link. This keeps one copy of the
code, and it keeps the tests away from anything that could reach the screen.

## Building

You need Xcode, rustup with the toolchain core pins in `rust-toolchain.toml`, and
`netkitty-core` checked out next to this repository at the commit in `CORE_COMMIT`.

```sh
scripts/build-core.sh
xcodebuild build -project NetKitty.xcodeproj -scheme NetKitty -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build \
  -skipPackagePluginValidation -skipMacroValidation
open build/Build/Products/Debug/NetKitty.app
```

`scripts/build-core.sh --update` moves to whatever the core checkout has at `HEAD`, and records
it in `CORE_COMMIT`.

A vault or account made with a core older than 0ff791a does not open with this build, because
derived keys changed. Use fresh ones. A local store from 0ff791a on moves to the current schema
by itself.

### Signing and the Keychain

Secrets live in the Keychain, and never fall back to a file or to UserDefaults.

- **With a team signature**, the app uses the data protection keychain. The account key and
  secret keys sit behind user presence: Touch ID where available, the login password
  otherwise. Session tokens are not gated, because live sync rotates them while nobody is at
  the keyboard. The core reads gated items only inside its async calls, never on the main thread.
- **A Debug build with no team** is ad-hoc signed and can't use that keychain, so it falls
  back to the login keychain, with no Touch ID. The sidebar and Settings say so. The login
  keychain ties each item to the binary, so a rebuilt app may ask for your password to read
  what an earlier build stored.
- **A Release build with no team** refuses to store secrets instead of quietly losing the
  biometric gate. Settings says so.

To sign with a team:

```sh
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
```

Then set `DEVELOPMENT_TEAM` in that file, which git ignores. The entitlements must only be
applied with a real team signature, because AMFI kills an ad-hoc binary that claims
`keychain-access-groups`. A Developer ID build also needs a provisioning profile that grants
that entitlement.

To check a signed build by hand, open Settings, General. "Keys are kept" should say
"In the Keychain, protected by Touch ID". Lock the app, unlock it and expect Touch ID.

### App Sandbox

There is no App Sandbox in M1. The app opens outbound SSH connections, listens on ports the
user picks for forwards, and reads and writes files the user chooses for SFTP. Sandboxing
that is planned work, and it is not done.

## Testing

```sh
scripts/logic-test.sh
scripts/integration-test.sh
```

Both run with `swift test`, with no app and no host, so there is no window, no Dock icon and
no focus change. They use in-memory secrets and preferences, and they never touch the real
Keychain, Touch ID, the clipboard or your preferences. The build goes outside the checkout,
because a freshly built binary that reads from a protected folder such as `~/Desktop` raises
a macOS privacy prompt.

`scripts/integration-test.sh` starts a private PostgreSQL, `netkitty-server` and core's SSH
auth fixture, and the tests start a private `sshd` on loopback. Sessions on that `sshd` run
`/bin/sh`, so your login shell's startup files stay out of it, apart from `~/.zshenv`, which
`sshd` runs before any command.

There are no test targets with a host app, and none should be added: a hosted test launches
the app. If a test needs a host, move what it tests into `NetKittyLogic/`.

### UI tests: dedicated machines only

**Only run `scripts/ui-test.sh` on a dedicated machine or a VM that nobody is using. Never run
it on a developer's working session.**

XCUITest takes over the real mouse and focus on whatever session is logged in. This suite
once raised macOS logout dialogs on a person's screen four times, overwrote their clipboard
and recorded their desktop. The likely cause of the dialogs is synthetic typing: keystrokes
combine with any modifier a person is holding, and Cmd plus a capital Q is the logout shortcut.

So the test sends no keystrokes at all. Test data comes in through `NETKITTY_SEED_FILE`, a
launch hook that exists only in Debug builds. See `NetKittyLogic/App/DebugSeed.swift`. The test
stays off the clipboard, with screen recording off, and takes no screenshots. It is still not
safe beside a person, so the script refuses to run unless it is told the machine is dedicated.
Never add `typeText` or `typeKey` to it.
