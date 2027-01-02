<p align="center">
  <img src="Resources/AppIcon-preview.png" alt="Quantum Notes icon" width="180">
</p>

<h1 align="center">Quantum Notes</h1>

<p align="center">
  <b>English</b> · <a href="README-hu.md">Magyar</a>
</p>

<p align="center">
  An encrypted notes app for macOS (SwiftUI) with post-quantum cryptography.<br>
  Folders, tags, note links, version history, attachments, search, automatic backups and sync through an encrypted folder.
</p>

> **Status:** early 0.x, not independently audited. Do not rely on it as your only copy of important data, and read [Known limitations](#known-limitations) first. The interface is available in English, German and Hungarian.

## Screenshots

<p align="center">
  <img src="docs/screenshots/en/02-notes-editor.png" alt="Folders with icons, colors and levels, the note list and the Markdown editor" width="900">
</p>

| | |
|---|---|
| <img src="docs/screenshots/en/03-preview-inline-image.png" alt="Preview with an inline image"> **Preview** with inline images, note links and attachments | <img src="docs/screenshots/en/04-history.png" alt="History panel with a diff"> **History**: every change, line by line, restore behind a confirmation |
| <img src="docs/screenshots/en/05-folders-and-photo.png" alt="Subfolders with icons and a photo"> **Folders** with icons, colors, levels and note counts | <img src="docs/screenshots/en/06-trash.png" alt="Trash"> **Trash**: deleted notes and folders can be restored |
| <img src="docs/screenshots/en/07-settings-security.png" alt="Security settings"> **Security** settings: Argon2id, password, recovery key, key rotation | <img src="docs/screenshots/en/08-settings-backup.png" alt="Backup settings"> **Backup**: scheduled, signed, encrypted |
| <img src="docs/screenshots/en/01-setup.png" alt="Create a vault"> **First start**: a new encrypted vault | <img src="docs/screenshots/en/10-locked.png" alt="Locked vault"> **Locked**: password or Touch ID |

The screenshots show fictional sample notes.

## Download

Get the latest `QuantumNotes-<version>.dmg` from [Releases](https://github.com/ptzool/quantum-notes/releases), open it and drag **QuantumNotes** to **Applications** (macOS 26+, Apple silicon). Builds are not notarized yet, so confirm the first launch in System Settings › Privacy & Security › **Open Anyway**. Every release has `SHA256SUMS.txt` and a GitHub build attestation; see [Releases and versioning](#releases-and-versioning).

## Goal

A notes app whose data stays protected even if the storage provider, the sync provider or a stolen disk is in an attacker's hands, and that is prepared for quantum computers that do not exist yet.

- **Zero trust in storage:** every file is encrypted on its own. The sync provider only sees random-named, padded blobs, and swapped, deleted or rolled-back files are detected.
- **Two-factor unlock:** a password **and** a per-device 256-bit client key are required. A stolen vault plus a guessed password is not enough.
- **Post-quantum:** ML-KEM-1024 for device pairing, ML-DSA-87 for signatures, AES-256 for content.
- **Offline-first, your data:** no server, no account. The vault is a folder that you sync, back up and rotate yourself.
- **Still pleasant to use:** fast search, a Markdown editor, links, history, Touch ID.

## Where we are

A working first version for daily use (0.x). The Core layer is covered by 166 tests.

### Writing

- Markdown editor with live syntax highlighting, formatting bar, edit/preview mode and word count
- Folders and **subfolders** of any depth, collapsible, movable by drag and drop or from a menu
- Per-folder **icon** (56 SF Symbols), **color** (12) and **level** (0 to 5, higher levels are listed first)
- Tags, filtering by tag, deleting a tag from all notes
- **AI blocks (optional, off by default):** write an instruction in an ` ```ai ` block, press the sparkles button in the formatting bar (or Run in the preview), and a local [Ollama](https://ollama.com) model writes the result below the block. Only the current note is sent, only to the configured address (this computer unless you allow otherwise in Settings › AI). Running again replaces the result; the change is recorded in the history
- **Tasks view:** every open `- [ ]` item of all notes in one list, click to jump to the line, tick to complete
- **Templates and daily note:** built-in and own templates (notes in the "Templates" folder, `{{date}} {{time}} {{datetime}} {{weekday}} {{title}}`), a daily note per day (⇧⌘D)
- **Link graph** of the `[[links]]` (⇧⌘G): pan, zoom, local view around the selected note
- **Rename-proof links:** the link picker inserts `[[id:<12 hex>|Label]]`; renaming a note updates the labels, and `[[Old title]]` links follow it
- **Note links** as `[[Note title]]` and `[[Note title|label]]`: click to jump, create the target if missing, backlinks, a back button
- **History**: a side panel with every change (when, how many lines, line-by-line diff), restore behind a confirmation, "copy to a new note"
- **Trash**: deleted notes can be restored; emptied by hand or automatically after 7, 30 or 90 days
- **Multiple attachments** per note, also by drag and drop
- **Inline images**: paste (⌘V), drop or insert an image and it shows in the preview, decrypted in memory only
- Sorting by modified date, created date or title, and **manual order by drag and drop**
- Fast, accent- and case-insensitive full-text search (kept in memory only)

### Security

- AES-256-GCM with a separate key per file, padding, encrypted metadata, random (UUID) file names
- Password (**Argon2id**, 256 MiB) plus client key, Touch ID, recovery key, **Shamir splitting** into k of n shares
- Increasing delay after repeated wrong passwords; warning when FileVault is off
- Backups restore only after proving, with the password and client key, that they come from your vault
- **ML-KEM-1024** device pairing with fingerprint comparison
- **Rollback and deletion protection:** signed manifest plus the last state each device has seen
- **Key rotation:** crash-safe master key rotation, client key rotation
- Screen capture exclusion (on by default, can be turned off in Settings › General), no core dumps and no debugger attach in release builds, key buffer wiping, clipboard auto-clear
- Auto-lock on inactivity, sleep, screen lock and user switch

### Backup and tools

- **Signed (ML-DSA-87) single-file backup** with path and signature checks on restore
- **Automatic backup** into a chosen folder: scheduled, only when something changed, on lock, with pruning of old backups
- **Joplin import** from a JEX archive or RAW export folder: notebooks, tags, to-dos, attachments and note links
- `qn` command-line tool for listing, searching, viewing and exporting
- App icon
- Interface and `qn` messages in **English, German and Hungarian** (follows the system language, or pick one in Settings › General)

## Roadmap

The detailed numbered task list is in [`.kiro/specs/quantum-notes/tasks.md`](.kiro/specs/quantum-notes/tasks.md) (in Hungarian).

| Stage | Content | Status |
|---|---|---|
| **0.1 Foundation** | Vault, encryption, SwiftUI app, `qn`, backup, device pairing | done |
| **0.2 Protection** | Rollback protection, memory and screen protection, key rotation, Shamir | done |
| **0.3 Usability** | Subfolders, folder style, history, links, editor, sorting, automatic backup, icon | done |
| **0.4 Hardening** | Argon2id instead of PBKDF2 (versioned, migrated on password change), local delay after wrong passwords, FileVault check, strict backup origin check | done |
| **0.5 Data handling** | Trash with restore (done), merge or conflict copies when two devices edit at once, import from Obsidian folders, in-memory attachment preview | planned |
| **0.6 Hardware and distribution** | Developer signing, App Sandbox, hardened runtime, Secure Enclave (KEM key, client key wrapping), notarization | planned, needs an Apple Developer certificate |
| **0.65 Open source** | Localization (English, German, Hungarian: done), CI and releases with DMG installer, GPL-3.0 license (done), contributing guide | in progress |
| **0.7 Quality** | Testable `AppState` layer, `qn` integration tests, Keychain/Touch ID tests in a signed build, fuzzing of file readers, larger padding blocks | planned |
| **1.0** | Independent security audit, iOS app built on the Core library (Secure Enclave, same pairing flow) | goal |

Not planned: a sync server, cloud accounts, or real quantum key distribution (QKD needs special hardware).

## Quick tour

- **Folders:** the `+` in the sidebar or the toolbar folder button creates a folder, or a subfolder if a folder is selected. Move folders and notes by drag and drop or the context menu, collapse with the chevron. "Icon and level…" in the context menu sets icon, color and level.
- **Sorting:** the toolbar menu with the up-down arrows picks the key and direction. For manual order, drag a note to another position in the list, which switches the list to "Manual". While searching, the match order applies.
- **Links:** `[[Note title]]` or `[[Note title|label]]`. Click in the editor or the preview to jump. An orange link points to a note that does not exist yet and creates it on click. The top-left arrow goes back. Matching ignores case and accents. `[[id:…|label]]` links point at a note by id and keep working after a rename; an id link to a deleted note never creates a new one.
- **History:** the toolbar clock button opens a side panel with the note's changes. Saves within 5 minutes fold into one version, at most 60 versions are kept. Restoring asks for confirmation and keeps the replaced state as its own version. Recording can be turned off in Settings › General.
- **Trash:** deleting a note (context menu, ⌫, or dragging it onto Trash) moves it to the trash with its attachments and history. Deleting a folder moves the folder, its subfolders and all their notes to the trash; restoring a note brings its folders back. A trashed note is read-only; restore it or delete it permanently from the context menu or the banner. "Empty trash…" deletes everything in it. Settings › General sets automatic emptying (7, 30 or 90 days, or never; default 30). The trash state syncs with the note, so other devices see it too. `qn` ignores trashed notes.
- **Tags:** right-click a tag and choose delete to remove it from all notes.
- **Automatic backup:** Settings › Backup. It writes timestamped `QuantumNotes-YYYYMMDD-HHMMSS.qnbackup` files (every 15 minutes, hourly, every 6 hours or daily), only when something changed, and also on lock. Older automatic backups beyond the chosen count are removed, other files are never touched. It runs only while the vault is unlocked.
- **Images:** paste a screenshot or copied image with ⌘V, drop an image file into the editor, or use the photo button. The image is stored as an encrypted attachment and the text gets `![name](attachment:<id>)`, which the preview renders. Images are decoded in memory and never written to disk in plaintext. `qn export` rewrites these references to the exported files.
- **Attachments:** attach any number of files with the Add button or by dropping them on the note.
- **Import from Joplin:** in Joplin use File › Export all › JEX (or RAW), then File › Import from Joplin… in Quantum Notes (or Settings › Backup). Everything goes into a new folder named "Joplin import (date)". Notebooks keep their nesting, tags and the to-do flag become tags, attachments are encrypted into the vault, `[label](:/id)` links become `[[Title|label]]`, and attachment links become a 📎 marker. Encrypted, trashed and conflict items are skipped and counted. The export itself is unencrypted, so delete it afterwards.
- **Keys:** Settings › Security: change password, show or split the recovery key, rotate the master key or client key, approve new devices.

## Build and run

Requires macOS 26+ and a Swift 6 toolchain (Command Line Tools are enough, Xcode is not needed).

```sh
./scripts/build-app.sh      # build/QuantumNotes.app
open build/QuantumNotes.app
swift test                  # Core tests
```

Signed with a developer certificate (`SIGN_IDENTITY="Apple Development: ..." ./scripts/build-app.sh`), the Touch ID key is protected by a Keychain access control. With the default ad-hoc signature, Touch ID is only a biometric gate inside the app.

The app icon is generated by `swift scripts/make-icon.swift` (`Resources/AppIcon.icns`) and copied into the bundle by the build script.

## Languages

The app follows the macOS language order and falls back to English. Settings › General › Language overrides it (takes effect after a restart). The `qn` tool uses `QN_LANG`, then `LANG`/`LC_ALL`, e.g. `QN_LANG=de build/qn list`.

Translations live in `Resources/Localization/{hu,en,de}.lproj/Localizable.strings`. The key is the Hungarian source text. To add a language, copy `en.lproj`, translate the values, add the code to `L10n.supportedLanguages` and to `CFBundleLocalizations` in `scripts/build-app.sh`. `swift test` checks that every language has the same keys and placeholders, and that every `L10n.tr` key used in the code is translated.

## Releases and versioning

Versions follow [Semantic Versioning](https://semver.org): `MAJOR.MINOR.PATCH`, with `-beta.1` style suffixes for pre-releases. The git tag `vX.Y.Z` is the single source of the version: `scripts/build-app.sh` writes it into the app's `Info.plist` (shown in Settings › General and the About window) and into `qn --version`. Local builds that are not on a tag are marked `-dev+<commit>`.

**CI** (`.github/workflows/ci.yml`) runs on every push to `main` and every pull request on a GitHub-hosted macOS 26 runner: tests, app bundle build and a packaging smoke test.

**Release** (`.github/workflows/release.yml`) runs when a version tag is pushed:

```sh
scripts/release.sh 0.5.0          # checks clean main, runs tests and a build, creates the tag
git push origin main v0.5.0       # starts the release workflow
```

The workflow tests and builds the tag, then publishes a GitHub release with:

| Asset | Content |
|---|---|
| `QuantumNotes-X.Y.Z.dmg` | Installer: drag the app to Applications |
| `qn-X.Y.Z-macos-arm64.zip` | Command-line tool with its translations |
| `SHA256SUMS.txt` | Checksums of both files |

Release notes are generated from the Conventional Commit messages since the previous tag (`scripts/release-notes.sh`). Tags with a pre-release suffix become GitHub pre-releases. Each asset gets a SLSA build provenance attestation, verifiable with `gh attestation verify QuantumNotes-X.Y.Z.dmg --repo ptzool/quantum-notes`.

**Signing and notarization** are optional and switch on when these repository secrets exist (environment `release`): `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD`, `MACOS_SIGN_IDENTITY` (Developer ID Application), and for notarization `NOTARY_KEY_P8_BASE64`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` (App Store Connect API key). Without them releases are ad-hoc signed. The certificate goes into a temporary keychain that is deleted at the end of the job. This path is untested until a Developer ID is available (roadmap 0.6).

Workflow hardening: actions are pinned to commit SHAs (kept current by Dependabot), the default token has no permissions and each job asks only for what it needs, checkouts do not keep credentials, and the release job runs only for pushed tags, never for pull requests.

## Command-line tool (`qn`)

`build-app.sh` also produces `build/qn`. It unlocks with the same password and client key as the app. The password is read from the terminal, never from an argument or environment variable. The client key comes from the Keychain, or with `--recovery-key` you enter the recovery key (or its Shamir shares).

```sh
build/qn list
build/qn search "term" --tag proj
build/qn show <id-prefix>
build/qn attachment <id> 1 ./output.pdf
build/qn --recovery-key export ./plain     # UNENCRYPTED Markdown + attachments
build/qn --vault ~/iCloud/Vault tags
```

`export` and `attachment` write unencrypted files to disk (mode `0600`). `export` asks for confirmation and refuses to write into a non-empty folder.

## Layout

- `Sources/QuantumNotesCore`: encryption, vault, backup, search, history, links. UI-free, intended to be reused on iOS.
- `Sources/QuantumNotes`: the SwiftUI app.
- `Sources/qn`: the command-line tool.
- `Tests/QuantumNotesCoreTests`: tests for the Core.
- `Resources`: the app icon and the translations (`Resources/Localization/<lang>.lproj/Localizable.strings`).
- `scripts`: packaging and icon generation.

## Security model

| Layer | Approach |
|---|---|
| Content | AES-256-GCM, a separate HKDF key per file, AAD = kind + id (file swaps and tampering are detected) |
| Notes, folders | Title, body, tags, history and folder names are encrypted; file names are random UUIDs; 512-byte padding |
| Unlock | Password (**Argon2id** t=3, 256 MiB, 4 lanes; vaults from before 0.6 use PBKDF2-HMAC-SHA512 until upgraded) **and** a 256-bit client key together. KDF parameters in `vault.json` are versioned and bounded before any work. The Argon2 code is the unmodified reference implementation (`Sources/CArgon2`), checked against RFC 9106 test vectors |
| Wrong passwords | 3 free attempts, then 5 s, 15 s, 30 s … up to 15 min between attempts, for the app, `qn`, restores and in-app password checks. A speed bump at the keyboard; offline guessing is limited by Argon2id and the client key |
| Client key | Per device in the Keychain (this device only), plus a recovery key (Base32) |
| Touch ID | The master key in a biometric Keychain item, or (ad-hoc build) behind an in-app Touch ID gate |
| Device pairing | **ML-KEM-1024**: the new device places a public key in the vault's `devices/` folder, an unlocked device seals the client key with the KEM shared secret. A fingerprint comparison protects the exchange |
| Backup | The encrypted files in one archive signed with **ML-DSA-87**. Restoring requires the password and client key: they must open the archive's own `vault.json`, and the signer must be the key derived from that vault's master key. A re-signed, foreign or tampered backup is rejected before anything is written. Automatic backup writes the same archive into the chosen folder |
| Rollback and deletion protection | A signed (ML-DSA-87), sealed `manifest.qm`: per-file version and SHA-256, plus the hash of `vault.json`. Each device stores the last manifest sequence it has seen outside the vault folder, so an old manifest, swapped or deleted files raise a warning |
| Memory and display | Windows are excluded from screen capture (`sharingType = .none`), on by default and switchable in Settings › General. Release builds disable core dumps and debugger attach (`PT_DENY_ATTACH`). Intermediate buffers from password and key handling are wiped after use. A copied secret is marked concealed and cleared after 60 s, on lock and on quit (if not overwritten meanwhile) |
| Key rotation | Master key rotation is crash-safe: files are re-encrypted into staged `.new` copies, replacing `vault.json` is the commit point, then the copies move into place (an interrupted run finishes on next open). Client key rotation invalidates paired device approvals. The recovery key can be split with Shamir's scheme (GF(256)) into k of n shares |
| Search | In memory only, built on unlock, discarded on lock |
| Locking | Inactivity, sleep, screen lock, user switch |
| FileVault | Checked at launch (`fdesetup isactive`); a banner warns when it is off, because swap, the sleep image and temporary files could hold decrypted text |

AES-256 keeps its security margin against quantum computers. The post-quantum primitives (ML-KEM, ML-DSA) protect key transfer and signatures against "harvest now, decrypt later" attacks. Real quantum key distribution needs special hardware and is not used.

## Sync

The vault folder's files are individually encrypted and UUID-named, so they can be copied with iCloud Drive, Syncthing or any file sync. The app re-reads external changes every 5 seconds. A future iOS app can reuse the same Core library.

## Known limitations

- CryptoKit's `SymmetricKey` storage cannot be zeroed by hand, so unlocked keys disappear on lock by deallocation, not by immediate overwrite. A Swift `String` password cannot be wiped either. `SecureBytes` (mlock) exists but keys do not use it.
- `sharingType = .none` is not always honored for ScreenCaptureKit based capture on macOS 15 and later.
- Do not open the vault on another device during key rotation. After a master key rotation, the Touch ID item on other devices is invalid; unlock once with the password there, and their rollback state restarts.
- File sizes, modification times and the number of notes are visible to the sync provider.
- Two devices writing at once race on the single manifest, which can cause false warnings. "Accept current state" re-signs the manifest.
- While unlocked, files are re-hashed only when their modification time changes. The full check runs on unlock.
- Editing the same note on two devices at once lets the later save overwrite the other (no merge), and the overwritten version does not enter the history.
- Links resolve by title, so renaming a note breaks links to it.
- A note keeps at most 60 versions and about 1 MB of history text. Older ones drop off.
- Automatic backup does not run while the app is locked or closed. It runs in the background while you use the vault, so rarely a backup may contain a manifest and a file that differ slightly. After a restore this can show an integrity warning.
- Vaults created before 0.6 keep PBKDF2 until the password is changed or Settings › Security › "Upgrade to Argon2id" is used. Older app versions cannot open upgraded vaults (header version 2).
- The wrong-password counter lives in the user's state folder, so that user can reset it; it does not slow down offline attacks.
- "Save as" for an attachment writes it unencrypted to disk.
- If the password is lost and both the client key and recovery key are lost, the data cannot be recovered.
- AI blocks send the note text to Ollama in plain form, and Ollama may keep it in its own logs or cache. The app never executes anything the model returns.
- The app is not sandboxed. The biometric Keychain protection needs developer signing.

## Contributing and reporting security issues

- Bugs and ideas: open a GitHub issue. For pull requests, please describe the change briefly and add tests for Core changes (`swift test`).
- Please do **not** report vulnerabilities in a public issue. Follow [SECURITY.md](SECURITY.md).
- License: [GNU General Public License v3.0](LICENSE). Contributions are accepted under the same license.
