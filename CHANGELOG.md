# Changelog

## 1.2.0

- **Fans that help.** On wall power, CoolCharge can run the fans faster while the battery charges or is warm. Turn it on in Settings.
- **You choose the noise.** One slider on the panel goes from Quiet to Full. Rush has its own speed.
- **Always safe.** A hot processor makes the fans faster, and macOS gets them back when CoolCharge quits or the Mac sleeps.

## 1.1.0

- **Choose the start temperature.** Set how cool the battery must be before charging starts, for example 30°C. The default is still 2°C below the pause temperature.
- **A warm battery cools first.** The start temperature also applies when you connect the charger.
- **Never stuck in a warm room.** After 20 minutes of cooling, 2°C below the pause temperature is enough.

## 1.0.1

- **Four modes, always visible.** Automatic, Adapter only, Desk and Rush are on the panel instead of in menus.
- **Rush** charges to 80% or 100% without cooling breaks and shows about how long it takes. Apple's own heat protection stays on.
- **A full Rush stays full** until you unplug, for up to 3 hours. Before, the Mac could use the extra charge while still plugged in.
- **Choose before you plug in.** Rush or Adapter only can be selected on battery and starts with the charger, within 12 hours.
- **A line that adapts.** It offers Rush when you may leave soon, and Desk after 6 hours on the charger.
- CoolCharge now reacts at once when you connect or disconnect the charger.
- A plug that is loose for a moment does not cancel Rush.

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
