# Chronos for iOS

Native SwiftUI client (iOS 26, Liquid Glass) for Chronos, a personal calendar hub. It talks to the Chronos web's
`/ui-api` with the owner's session cookie, the same endpoints the web app uses.

- Screens: sign in, Today (brief + agenda), day / week / month, event detail / create / edit, natural-language quick
  add, Inbox (proposals: approve / discard / undo), planner week, insights, booking links, sources and sync,
  connected apps, settings.
- Today widget (home + lock screen) and local "starting soon" reminders.
- English and Hebrew (right-to-left).

The server address is not in the source. CI passes it as the `CHRONOS_HOST` build setting from a secret.

Build: `brew install xcodegen && xcodegen generate`, then open `Chronos.xcodeproj`. Run with the `-demo` launch
argument to use built-in demo data (UI tests and screenshots do this).
