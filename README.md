# Calendar Widget

A calendar that lives on the Mac desktop, behind your windows. It shows your events, notes and reminders, and unfolds like pleated paper.

<p align="center"><img src="docs/accordion.gif" width="600" alt="The Today, Notes and Reminders sections unfolding one after another"></p>

<p align="center">
  <img src="docs/light.jpg" width="49%" alt="The widget in light mode over a morning landscape">
  <img src="docs/dark.jpg" width="49%" alt="The widget in dark mode at night, with the day timeline open">
</p>

It is a small native app (SwiftUI), not a WidgetKit widget, because those have a fixed size and can't unfold.

**Needs:** macOS 15 or later. Developed and tested on macOS 27 with Apple silicon.

## Calendar

<p align="center"><img src="docs/calendar.gif" width="480" alt="Turning months, picking a month and year, and previewing a day"></p>

| To do this | Do this |
|---|---|
| Change month | Click ‹ or ›, or swipe sideways with two fingers on the calendar |
| Jump to a month or year | Click the month name or the year, then pick |
| Return to today | Click the small coloured dot beside the arrows. It appears when you have navigated away |
| Select a day | Click it. The first section then shows that day |
| Preview a day | Rest the pointer on it for about half a second |
| Move the widget | Drag any empty part of the card. The position is remembered |

- Dots under a date show events, in the colours of their calendars (up to three).
- Today is a filled circle, and the selected day has a ring.
- Days already past in the current month are slightly greyed.
- Weeks start on the day set in your Mac's region settings.

## Today

<p align="center"><img src="docs/timeline.jpg" width="420" alt="The day timeline, with the current time and a free gap marked"></p>

- **Next up:** the bar names your next event with a countdown, or its start time if it is an hour or more away.
- **Join:** appears from 30 minutes before a video call until it ends. It recognises https links to Zoom, Google Meet, Microsoft Teams, Webex, FaceTime, Whereby and Jitsi.
- **Timeline:** unfold the bar to see the day by the hour. All-day events are on top, overlapping events sit side by side, gaps of 45 minutes or more are labelled, and a red line marks the current time.
- **Open an event:** click it to see it in Calendar.
- **+** creates an event. See *Quick add*.

## Notes

- Unfold to see your 30 most recently edited notes from Apple Notes. Click one to open it there.
- **+** starts a new note. Return saves it, Option-Return adds a line, and Escape closes the box but keeps your text until you quit.
- New notes go to the default folder of your default Notes account.

## Reminders

- Lists open reminders from Apple Reminders (up to 60): overdue first, then by date, then undated.
- A red dot and a count show on the bar when something is overdue, even when folded.
- Click a circle to complete a reminder. Click it again within about 3 seconds to undo.
- Drag a reminder by its text onto a date to reschedule it. It keeps its time, and its timed alerts move with it. Hold it over ‹ or › to reach another month.
- **+** creates a reminder. With a time, you also get an alert.

Only one section is open at a time. Near the bottom of the screen, the card slides up to make room, then returns.

## Quick add

<p align="center"><img src="docs/quick-add.gif" width="480" alt="Typing 'Call the bank Monday 10:00' to create a reminder"></p>

Type a name with a day or time, in English. The line underneath shows how it was understood before you save.

| You type | You get |
|---|---|
| Lunch with Anna Friday 1pm | Friday, 13:00 |
| Meeting from 14:00 to 15:30 | 90 minutes, today or tomorrow if that has passed |
| Pay rent on 5 January | That date, no time |
| Stretch in 20 minutes | 20 minutes from now |
| Call Sam at 5 | 17:00 (1 to 7 are read as afternoon) |
| Buy milk | A reminder with no date, or an all-day event on the selected day |

Events last an hour unless you type a range. New items go to your default calendar and default reminders list.

## Weather

Off by default. Right-click the card and choose **Show Weather**.

- Today shows the current temperature. The other days of the coming week show high and low.
- Click the weather to open Apple's Weather app.
- Data comes from [Open-Meteo](https://open-meteo.com), refreshed about every 30 minutes.

## Appearance

<p align="center"><img src="docs/themes.gif" width="480" alt="Switching between light and dark, then into Quiet Mode and back"></p>

- Frosted glass that takes on the colours of your wallpaper, in light or dark.
- One accent colour per month.
- A glow that follows the day: cool at dawn, clear at noon, amber at sunset, deep blue at night. With weather on, it uses your local sunrise and sunset.
- Animations are reduced when *Reduce Motion* is on in System Settings.

## Right-click menu

| Item | What it does |
|---|---|
| Go to Today | Returns to the current month and day |
| Appearance | Automatic (follows the Mac), Light or Dark |
| Show All-Day Events | Shows or hides them in lists and dots |
| Show Notes | Shows or hides the Notes section |
| Show Weather | Turns weather on or off |
| Quiet Mode | Hides events, dots, notes and reminders, leaving a plain calendar |
| Open at Login | Starts the widget with your Mac |
| Quit Calendar Widget | Closes it |

## Quiet Mode with Do Not Disturb

macOS doesn't let a small app like this read Do Not Disturb, so Apple's Shortcuts app passes it on. In **Shortcuts > Automation**, make two automations for Do Not Disturb that run immediately and use **Open URLs**:

- When turning on: `calendar-widget://quiet/on`
- When turning off: `calendar-widget://quiet/off`

`calendar-widget://quiet/toggle` also works.

## Privacy

- Calendar, reminder and note contents are never sent anywhere by the widget.
- The only network request is for weather, if you turn it on. It sends your location rounded to one decimal place (about 11 km).
- Permissions requested: Calendars, Reminders, Notes (on first use) and Location (only for weather). Change them in System Settings > Privacy & Security.

## Installing a shared copy

1. Unzip, and move **Calendar Widget** to the Applications folder.
2. Open it. macOS will say it can't verify the app, because it isn't registered with Apple. Close that message.
3. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** beside Calendar Widget.
4. Allow Calendars and Reminders when asked.

Only do this with a copy that came directly from someone you trust.

To remove it, turn off Open at Login, quit, and drag the app to the Bin.

## Building

Needs only Apple's Command Line Tools (`xcode-select --install`), not Xcode.

```sh
./build.sh           # for this Mac, in build/
./build.sh --share   # Apple silicon and Intel, zipped in dist/
```

If the keychain holds a certificate named *Calendar Widget Local Signing*, the app is signed with it, so macOS keeps its permissions between versions. Otherwise it is signed ad hoc and macOS asks again after each rebuild.

| File | Contents |
|---|---|
| `Sources/main.swift` | Window, position, swipes, links, self-test |
| `Sources/Model.swift` | State, calendar and reminders access, saving and rescheduling |
| `Sources/Views.swift` | The card, accordion, cells and colours |
| `Sources/Timeline.swift` | Day timeline |
| `Sources/QuickAdd.swift` | Reading dates from typed text |
| `Sources/Notes.swift` | Apple Notes |
| `Sources/Sky.swift` | Living light and weather |
| `Sources/Reel.swift` | Records the clips and pictures above |

To run the self-test, which uses sample data and briefly covers the screen:

```sh
mkdir -p /tmp/shots
"build/Calendar Widget.app/Contents/MacOS/CalendarWidget" --selftest /tmp/shots
```

`--reel <folder>` in place of `--selftest` records the demo clips as numbered frames, also on sample data.

To adjust transparency, change the alpha values of `glass` in `Sources/Views.swift`.
