# CLI vNext readiness

This branch is prepared for owner review, not a published release. The prior
July assessment is preserved in [the archive](archive/RELEASE-READINESS-2026-07-31.md).

## Changed

The native Mac app, DMG scripts and app update flow are removed from the active
product. The CLI adds durable local installation, explicit update/rollback and
uninstall; service status checks actual liveness, custom state reaches the job,
and kernel locks protect daemon/operation ownership. Doctor no longer equates
CLI discovery with a running authenticated service.

## Review evidence

Tests cover launchd definitions, loaded/stopped versus live PID, transient-path
refusal, cross-process locking, stale PID recovery, doctor prerequisites and
install/upgrade/rollback/uninstall with preserved user data. The task's review
handoff records exact test counts, failed attempts and native lifecycle evidence.

## Still required before public distribution

- Owner before/after review and merge/publication decisions.
- Exact signed/notarized macOS CLI artifact and clean-machine runtime gates.
- Native Linux service/login and clean-runtime verification.
- Windows idle/process-tree/service validation; Windows remains manual preview.
- Explicitly authorized live provider smoke, account identity/usage-window checks.
- Existing-app migration with its old login item disabled.

No public signed CLI, generic provider activation, or unattended pre-login
recovery is claimed by this branch.
