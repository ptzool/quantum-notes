# Security policy

Quantum Notes is early software (0.x) and has not been independently audited.

## Reporting a vulnerability

Please do **not** open a public issue for security problems.

Use GitHub's private vulnerability reporting for this repository (Security tab, "Report a vulnerability"). Include:

- what you found and where (file, function),
- the impact you expect,
- steps or a test that reproduce it.

You can expect an acknowledgement and a first assessment; fixes for confirmed issues are released before details are made public.

## Scope

In scope: the vault format and cryptography (`Sources/QuantumNotesCore`), the app (`Sources/QuantumNotes`), the `qn` tool, and the build scripts.

Known limitations and non-goals are listed in the README under "Known limitations". Reports about those are welcome as suggestions, but are not treated as vulnerabilities.

## Pre-publication review (self-review)

Before the first public release the code was reviewed for secrets and for unsafe handling of untrusted input. Findings fixed in that pass:

- `vault.json` is unauthenticated input: PBKDF2 iteration count and salt length are now bounded (a tampered header could crash or hang unlock).
- Backup restore: length fields that do not fit in `Int` no longer trap, all paths are validated before anything is written, and duplicate paths are rejected.
- `qn` read passwords with `getpass`, which silently truncates at 128 characters; it now uses `readpassphrase` with a 1 KiB buffer that is wiped afterwards.

Still open, and tracked in the roadmap: Argon2id, rejecting (not only warning about) a backup signed by a different key, Secure Enclave key storage, App Sandbox, and an independent audit.
