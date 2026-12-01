# Holds

Holds blocks your work calendar for personal plans and shows your whole day
once, with no duplicates. It runs on your Mac and iPhone, with no server and no
account.

## What it does

- **Blocks time at work.** Add a plan to your personal calendar, and Holds puts
  a block on the same time in your work calendar. Colleagues see `Busy 🔒`
  by default.
  The title, notes, location and guests of your plan stay with you.
- **Shows your day once.** A regular calendar app shows each plan twice: the
  plan and its block. Holds shows it once, with a lock when it's blocked.
- **A full calendar.** Day, 3 Days, Week and Month. Create, move and delete
  plans right in Holds. Reminders with a time sit in the same day.
- **Mac and iPhone together.** One setup for both, synced through your iCloud.
  On Mac, Holds lives in the menu bar. On iPhone, there are widgets and a
  Shortcuts action that updates blocks when you close Calendar.

## How it works

Holds works with the calendar accounts already on your device, through Apple's
EventKit. It works with busy time: every pass collects the time your personal
plans take, compares it with the blocks it placed before, and creates, renames
or removes blocks to match. A block carries a short marker in its notes,
so Holds only ever touches its own blocks. Your meetings stay as they are.

Your calendars never leave your devices and the calendar services you already
use. Read the [privacy policy](https://ahodge.de/holds-privacy).

## Requirements

- iOS / iPadOS 17.6+ or macOS 14.6+
- Your work calendar added to the device (Settings › Apps › Calendar ›
  Calendar Accounts on iPhone, Internet Accounts on Mac). Tested with Google
  Calendar and Fastmail.

## Download

- iPhone and iPad: [App Store](https://apps.apple.com/app/holds-work-life-calendar/id6840369186)
- Mac: [Holds.dmg](https://github.com/notnvnton/holds/releases/latest/download/Holds.dmg),
  notarized, with automatic updates

## Building from source

1. Clone the repo and open `Holds/Holds.xcodeproj` in Xcode 27+.
2. Select your own Apple Developer team under Signing & Capabilities.
3. Build and run the `Holds` scheme for Mac or `HoldsPhone` for iPhone.

The sync logic lives in the `SyncCore` package with no UI and is covered by
tests:

```sh
swift test --package-path SyncCore
```

`holds-cli` in the same package runs a sync pass from the Terminal and shows
the plan before it writes anything.

## Contributing

Issues are welcome. For anything larger than a small fix, open an issue first.

## Support

Questions and bug reports: holds@ahodge.de or a GitHub issue.

## License

[GNU AGPL v3](LICENSE) © 2026 Anton Hodge
