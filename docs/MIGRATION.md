# From the 0.0.1 Mac app

1. Open the old app's Settings and turn off Launch at Login. Quit QuotaWake.
2. Keep your existing state directory; do not delete settings, quota files or logs.
3. Build/install the new CLI into a fixed path with `quotawake install`.
4. Run the installed `setup` and inspect `status`. Review enabled tools, prompt,
   activity condition and pause state before enabling background work.
5. Run `service install`, then `doctor` and `service status`. A live PID is needed
   for running; an installed plist alone is not proof. Close the terminal and
   inspect status from a new one. Recheck after your next desktop login.
6. Once satisfied, remove the old app. The old public DMG remains in release history.

The daemon does not run before desktop login, wake a sleeping Mac, or bypass
provider limits. In server/SSH use, the normal activity gate may wait even while
an agent is doing work. Do not disable it without choosing that policy explicitly.

Rollback: stop the new service, use CLI `rollback` if an update failed, or
`service uninstall` before returning to the old app. Never enable two schedulers
for the same accounts together. Uninstalling the CLI preserves the state directory.
