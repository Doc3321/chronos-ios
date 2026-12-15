# Chronos for iOS

Native SwiftUI calendar (iOS 26, Liquid Glass). Three ways in, chosen on the welcome screen:

- **Use on this iPhone**: a complete calendar stored on the device (`Core/Local`: events, repeats, calendars,
  daily brief, on-device English/Hebrew quick add). No account, no network. More → Delete all data erases it.
- **Explore with sample data**: every screen on a built-in demo week (`Core/Demo.swift`). Nothing is saved.
- **Sign in to a Chronos server**: the owner's self-hosted hub. Talks to the Chronos web's `/ui-api` with the
  session cookie, the same endpoints the web app uses.

The first two are answered in-process by `OfflineURLProtocol` (same `/ui-api` shapes), so screens don't care
which mode is on. Server-only screens (Inbox, Plan, insights, booking links, sync, connected apps) are hidden on
this iPhone. Privacy policy and support pages live in `docs/` (GitHub Pages of the public build repo).

- Screens: sign in, Today (brief + agenda), day / week / month, event detail / create / edit, natural-language quick
  add, Inbox (proposals: approve / discard / undo), planner week, insights, booking links, sources and sync,
  connected apps, settings.
- Today widget (home + lock screen) and local "starting soon" reminders.
- English and Hebrew (right-to-left).

The server address is not in the source. CI passes it as the `CHRONOS_HOST` build setting from a secret.

Build: `brew install xcodegen && xcodegen generate`, then open `Chronos.xcodeproj`. Run with the `-demo` launch
argument for tests (never touches a server); `CHRONOS_MODE=local|sample`, `CHRONOS_SIGNED_OUT=1`,
`CHRONOS_RESET=1` and `CHRONOS_SEED_LOCAL=1` set up UI-test states. Unit tests: `ChronosTests` (recurrence, the
local backend, the quick-add parser).
