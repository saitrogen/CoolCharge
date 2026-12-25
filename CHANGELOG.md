# Changelog

## 1.0.0

- **New panel.** One small screen shows what the battery did, what happens next, and when it will be ready. Orange marks are cooling breaks. Point at the line for details.
- **Settings window.** All options are in one separate window.
- **Sleep protection.** A sleeping Mac now charges only a small step at a time. CoolCharge checks the temperature before it allows more.
- **Limit restored on quit.** Quitting during a cooling pause no longer leaves the battery stuck at a low limit.
- **Start at login.** A switch opens CoolCharge when you sign in, so heat protection is always there.
- **Low battery fix.** The heat pause now works below 13%. Before, the charging backend rejected it.
- **Last 7 Days.** See time charged hot, the peak temperature, pauses, and a 24-hour temperature line. The data stays on your Mac.
- **Desk mode.** Rest at a lower level while plugged in for long periods, without draining the battery on purpose.
- **Ready by.** Choose a time, and CoolCharge reaches your full target by then if the battery stays cool.
- **In-app updates.** CoolCharge checks GitHub for signed updates and installs them when you approve.
- **Prepared for macOS 27.** CoolCharge recognizes Apple's own charge limit when `batt` uses it. Not yet tested on macOS 27.

**Coming from 0.2.0 or older?** Those versions cannot update themselves. Download 1.0.0 and drag it to Applications by hand, once.
