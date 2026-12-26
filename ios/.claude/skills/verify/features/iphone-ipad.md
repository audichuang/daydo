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
- **Parallel suites on separate Macs.** Before scheduling the final suites check `ios-remote --check`. If the remote is available and no saved login is needed, run one suite locally and one using [remote-suite.sh](../scripts/remote-suite.sh) (from the same frozen source revision):
  ```bash
  bash "$S/remote-suite.sh" iphone .agent-work/<unique-topic> [xcodebuild test arguments...]
  ```
  Use `ipad` for the iPad suite. The helper reads the resident runtime, creates a unique remote-only DD temporary device, runs the existing locked test script, records its UDID/log/shots, and verifies cleanup even on a failed test. The caller's environment is not needed for shots. Exit 75 means it did not create a local temp: use the local resident suite or report the resource blocker. For 255 the remote result is unknown; check its actual state before restarting. Evidence is pulled to the worktree path; move it to the main checkout before cleanup. Remote uses its own vault, never recreate a missing DD resident. After editing the helper, run `bash "$S/tests/test_remote_suite.sh"` (stubs, no actual simulator).
- **Actual window handoff.** When presentation or size-class behavior changes, take a lease with `ios/scripts/uitest.sh up ipad` and launch the current Debug build with demo data (use the build installed by the suite).
  - Open a task detail. Use `axe displays --udid <UDID>`, `axe describe-ui --udid <UDID>` and a screenshot to locate the bottom-right window resize handle. Drag it inward with `axe drag --start-x <x> --start-y <y> --end-x <x> --end-y <y> --udid <UDID>` (screen points, not screenshot pixels) until compact layout appears; drag it back to regular width.
  - Verify the same task has exactly one `taskTitleField`, the compact sheet replaces the side panel, and widening does not open a second editor. Repeat with edited text and an unconfirmed date change: text autosaves, the date draft is cancelled across shells. Close the sheet and reopen to verify the regular side panel. Capture AX and screenshots at each width.

## Gotchas

- For animation timeouts, follow the contention rule in `ios/SIMULATORS.md`; for a failed assertion, use the triage procedure in `../SKILL.md`. A successful manual reproduction is diagnostic evidence, not a replacement for the required green suite.
