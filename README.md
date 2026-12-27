# CoolCharge

<p align="center">
  <img src="Resources/AppIcon-master.png" width="160" alt="CoolCharge app icon: an icy battery with a snowflake and charging bolt">
</p>

CoolCharge is a native macOS menu-bar controller for Apple-silicon MacBooks. It adds temperature-aware charging, configurable charge targets, live battery information, and a manual adapter-only hold without intentionally discharging the battery.

> [!IMPORTANT]
> CoolCharge is an independent utility, not an Apple product. It relies on the open-source `batt` daemon for privileged charge control. Apple firmware safety systems remain active.

## Features

- Live charge percentage, temperature, cycle count, power flow, voltage, current, capacity, and health.
- Compact menu-bar status that communicates charging, cooling hold, adapter-only hold, and override states.
- Adjustable normal charge target.
- Thermal pause and resume hysteresis to avoid rapid charge switching.
- Four modes on the panel: **Automatic**, **Adapter only**, **Desk** and **Rush**.
- **Rush** to 80% or 100% when charge is more urgent than the custom temperature rule. It can be chosen before you connect the charger.
- **Sleep protection:** a sleeping Mac may charge only a small step until the temperature is checked again.
- **Desk mode** rests the battery at a lower level, and **Ready by** reaches the full target at a time you choose.
- **Last 7 Days** shows time charged hot, peak temperature, pauses, and a 24-hour temperature line.
- Start at login, and signed in-app updates that you approve.
- Native SwiftUI interface with no account and no analytics. Battery history stays on your Mac. The only network request is the update check to GitHub, which you can turn off.

## Behaviour

- Normal charge target defaults to 80%.
- At the configured battery temperature, charging pauses at the current percentage while the adapter remains available to power the Mac.
- Charging pauses at the configured temperature and starts again at the start temperature you choose (2°C lower by default), only after the hold has lasted at least five minutes and two consecutive cool readings have confirmed the temperature.
- The start temperature also applies when you connect the charger: a battery that is warm from use cools first.
- If the battery cannot reach a low start temperature in 20 minutes, for example in a warm room, 2°C below the pause temperature is enough. A lower start temperature makes charging cooler but slower.
- **Fan control** is optional. On wall power, the fans run at the speed you choose, in every mode. Rush has its own speed. **Quiet** leaves the fans to macOS. Do not use another fan-control app at the same time.
- A hot processor makes the fans faster than you chose. macOS gets the fans back when CoolCharge quits, when the Mac sleeps, and at most 2.5 minutes after a crash.
- The custom temperature rule applies at every battery percentage; use **Rush** when charge is more urgent than the custom thermal preference.
- **Adapter only** holds the battery at its current level until you unplug or choose another mode.
- **Rush** ignores the custom temperature threshold until 80% or 100% is reached, or until you unplug. It also continues, or starts if you chose it on battery, while the Mac sleeps.
- After a Rush above the normal target, the battery is kept at that level until you unplug, for up to 3 hours.
- After that, the normal charge target returns, even when the battery is above it.
- Before sleep, the limit becomes about 3% above the current charge (6% with native macOS 27 control). Short background wakes check the temperature and allow the next step only with a fresh, cool reading. Overnight charging can therefore be slower.
- **Desk mode** never discharges the battery on purpose. If the charge is between the rest level and the charge target, CoolCharge holds it there. Above the charge target, firmware may use the battery until it reaches the target.
- **Ready by** starts early enough for the measured charging speed. Heat protection still has priority, so a hot battery can be late. A sleeping Mac charges only during short background wakes, so for the most reliable result keep the Mac awake.
- Quitting restores the normal charge target, so a cooling hold is never left behind. A crash or forced quit cannot do this; opening CoolCharge again corrects it.
- `batt` does not accept limits below 13%, so a pause below that level takes effect at 13%.
- Apple firmware thermal protection is never disabled.

## Charging backend and setup

CoolCharge reads temperature itself, but it intentionally delegates privileged charging control to the free, open-source [`batt`](https://github.com/charlie0129/batt) daemon. It never runs downloaded shell scripts. It needs an administrator password only if you turn on fan control: macOS then asks for it once to install a helper that can only set the fan speed. **Turn off** in Settings removes the helper; do this before you delete the app.

Install and start the Homebrew `batt` service. Its service definition grants non-root client access so the menu-bar app can request charge limits:

```sh
brew install batt
sudo brew services start batt
```

Do not install `batt` using multiple methods at the same time. Disable macOS **Optimized Battery Charging** and the built-in **Charge Limit** while using CoolCharge; otherwise the controllers can conflict.

Until `batt` is installed, CoolCharge operates as a read-only battery-temperature monitor and its charging buttons remain disabled.

On first launch, CoolCharge’s setup assistant checks battery telemetry, distinguishes a missing `batt` installation from a stopped daemon, and inspects macOS for active Apple charging policies. It provides copyable setup commands and direct links to Terminal, the official `batt` guide, and Battery Settings. Because macOS does not reliably expose both Battery Settings switch positions through a public API, the assistant asks for one manual confirmation after reporting everything it can verify.

### macOS 27

On macOS 27, `batt` 0.9 and later can use Apple's own charge limit. CoolCharge recognizes this mode and does not report it as a conflict. macOS may then use the battery until it reaches the limit, even while plugged in. Charging also restarts only about 5% below a limit, so a target very close to the current charge may not start charging. `batt` has an experimental option to prevent this; see its documentation. CoolCharge has not been tested on a Mac with macOS 27.

## Requirements

- An Apple-silicon MacBook.
- macOS 13 or newer.
- The `batt` daemon for charge-control features.
- Xcode with command-line tools to build the app and compile its asset catalog.

## Install from the DMG

1. Download the newest CoolCharge DMG from the [latest GitHub release](https://github.com/saitrogen/CoolCharge/releases/latest).
2. Open the DMG and drag **CoolCharge** onto the **Applications** shortcut.
3. Start the `batt` service as described above, then open CoolCharge.

The current community build is ad-hoc signed because it does not yet have an Apple Developer ID certificate or notarization. On first launch, macOS may require you to Control-click the app and choose **Open**, or approve it under **System Settings → Privacy & Security**. The SHA-256 checksum is included with every release.

## Build from source

```sh
git clone https://github.com/saitrogen/CoolCharge.git
cd CoolCharge
zsh Scripts/build-app.sh
```

The locally signed application is created at `CoolCharge.app`. You can launch it directly or copy it to `/Applications`.

Create a compressed drag-to-Applications DMG with:

```sh
zsh Scripts/package-dmg.sh
```

The DMG and its SHA-256 checksum are written to `dist/`.

Run the policy tests with:

```sh
swift test --disable-sandbox
```

## Safety and firmware note

On newer `20xxx` firmware, Apple firmware owns the charge-limit decision. When the battery is above a configured limit, firmware may briefly use the battery until it returns to the configured range. CoolCharge therefore holds at the current rounded percentage and does not use `batt adapter disable`, which would deliberately disconnect wall power and discharge the battery.

CoolCharge reduces avoidable heat exposure; it cannot guarantee battery health or prevent normal ageing. Always keep macOS and firmware protections enabled.

## License

CoolCharge is available under the [MIT License](LICENSE). `batt` is a separate project with its own license and release process.
