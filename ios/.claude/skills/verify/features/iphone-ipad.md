# iPhone and iPad

The XCUITest suites are the regression gate for compact tabs and iPad regular-width workspaces. Actual iPad window resizing requires the manual journey below; rotation alone does not prove a size-class handoff.

## Sub-features

- `ipad-suite` `DayDoIPadTests` covers the split view, inline detail, trash and settings sub-pages (each has lost data or been covered before).
- `iphone-suite` `DayDoFlowTests` covers the compact flows.
- `ipad-window-handoff` shrinking an open iPad editor to compact width and widening again leaves exactly one editor.

## How to get to it (user POV)

- The app on the `DD iPhone 18 Pro` / `DD iPad Pro 11` simulators.

## Driving it with uitest.sh

Preconditions:

- No other session holds a lease on the simulator (`uitest.sh` returns 8 otherwise).

- **iPad.** `ios/scripts/uitest.sh ipad` for the whole suite; required before merging any change under `ios/DayDo/Screens`.
- **iPhone.** `ios/scripts/uitest.sh iphone`.
- **Screenshots.** `TEST_RUNNER_DAYDO_SHOTS=<dir> ios/scripts/uitest.sh ipad -only-testing:DayDoUITests/DayDoIPadTests/<method>`.
- **Parallel suites on separate Macs.** Check `ios-remote --check` before scheduling the suites, not after waiting for local build slots. If remote is available and no saved login is required, run one suite remotely while the other runs locally.
  - The remote vault is independent and may not contain the resident DD archive. For a parallel run, create a unique `DD tmp <topic>` on the confirmed remote host, with the matching device type/runtime (inspect `xcrun simctl list devicetypes` and `xcrun simctl list runtimes`); never create a missing resident DD device. Abort before creation if ios-remote falls back unexpectedly to the local host.
  - Use `ios-remote --pull <repo-relative-evidence-dir> -- <command>`. Record the created UDID and run `ios/scripts/uitest.sh "<temp name>"`. Set `TEST_RUNNER_DAYDO_SHOTS` inside the remote command, since the caller's environment is not forwarded; write logs and shots under the pull directory.
  - In an EXIT trap (also on test failure), run `ios/scripts/uitest.sh down "<temp name>"`; check `sim-vault status --json "<temp name>"` for that UDID, no leases, and Shutdown before deleting only that UDID. Preserve the test exit code. Copy pulled evidence to the main checkout before removing the worktree.
- **Actual window handoff.** When presentation or size-class behavior changes, take a lease with `ios/scripts/uitest.sh up ipad` and launch the current Debug build with demo data (use the build installed by the suite).
  - Open a task detail. Use `axe displays --udid <UDID>`, `axe describe-ui --udid <UDID>` and a screenshot to locate the bottom-right window resize handle. Drag it inward with `axe drag --start-x <x> --start-y <y> --end-x <x> --end-y <y> --udid <UDID>` (screen points, not screenshot pixels) until compact layout appears; drag it back to regular width.
  - Verify the same task has exactly one `taskTitleField`, the compact sheet replaces the side panel, and widening does not open a second editor. Repeat with edited text and an unconfirmed date change: text autosaves, the date draft is cancelled across shells. Close the sheet and reopen to verify the regular side panel. Capture AX and screenshots at each width.

## Gotchas

- For animation timeouts, follow the root simulator contention rule; for a failed assertion, use the triage procedure in `../SKILL.md`. A successful manual reproduction is diagnostic evidence, not a replacement for the required green suite.
