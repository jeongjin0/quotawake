# CLI release gates

The active product has no `.app` or DMG release target. Preserve the public signed
v0.0.1 DMG as historical evidence; do not overwrite or delete its assets.

Current source installs from a local build. `install`, `upgrade --from`, rollback
and uninstall do not fetch code. Do not advertise a signed stable CLI binary
until the exact candidate has passed native packaging and trust checks.

Before any public CLI release:
1. Match the approved SemVer in version.env, CLI output, tag and archive names.
2. Run macOS/Linux build and tests; keep Windows labelled preview until native gates pass.
3. Exercise fake-provider setup, profile/source selection, accurate doctor/status,
   service login startup, terminal independence, duplicate ownership, stop/start,
   upgrade failure/rollback and uninstall on supported native hosts.
4. Preserve legacy app settings/logs and verify migration with its old login item off.
5. Verify runtime dependencies on clean machines without a Swift toolchain.
6. Package with `Scripts/package_cli.sh` / Windows preview script, include licenses,
   verify archive checksums and extraction paths.
7. For macOS distributions, use the existing authorized Developer ID/notary setup
   on the signing host and validate the exact distributed container and binary.
   No credentials belong in source, shell output or review artifacts.
8. Publish only after the owner's publication approval. Do not open a PR merely
   to wait for CI when the current task is awaiting a before/after review.

Building, testing and preparing a review do not constitute a public release.
