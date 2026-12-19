# Pulse

A local system monitor for Apple silicon, built with SwiftUI, Swift Charts, Mach and IOKit. Requires macOS 14 or newer. The app has no package dependencies, servers, analytics or privileged helper.

## Run or install

For a fresh checkout, install Xcode 16 or newer and run these commands in Terminal to build and open Pulse.

```sh
git clone https://github.com/ngydng/Pulse.git
cd Pulse
./Scripts/build.sh
open dist/Pulse.app
```

Pulse starts in the menu bar with no Dock icon or open window. Click the CPU reading in the menu bar and choose **Open Dashboard**.

To install, click the power button in the menu bar overview to quit Pulse, then drag the app into Applications or your own `~/Applications` folder. You can also unpack `dist/Pulse.zip` first. The ZIP contains the same app.

This is an ad-hoc signed local build. It has no Developer ID signature or Apple notarization. If you move it to a different Mac, building from source there is the most reliable option.

## Using Pulse

- To start Pulse automatically when you sign in, open the installed app, click the gear and turn on **Launch at Login**. Pulse starts in the menu bar with the dashboard closed. If macOS requires approval, click **Allow Pulse in Login Items…** and enable Pulse in System Settings. Turning the switch off leaves the current session running. This option requires the built app bundle.
- Select **1m**, **5m**, **15m** or **60m** for all three charts. Hover over a chart to see a timestamp and value. The chart history grows as readings arrive, up to the selected duration. Only the last hour is held in memory. Quitting clears it.
- Click a CPU, GPU or RAM card for details. **Back** returns to the overview. The time range stays selected. CPU and RAM have independent process filters, sort orders and column menus.
- Choose **Top Applications**, **All Applications** or **All Processes** from the table heading. Top shows the ten busiest apps for the chosen metric and keeps selected apps visible. Click the active metric again to reverse the sort. ⌘F opens search, switching from Top to All Applications when necessary.
- Click to select, ⌘-click to add or remove a row, and Shift-click to extend the selection. With the table focused, ⌘A selects the filtered list and Escape clears selection. Right-click for actions or double-click to inspect a process. Inspector graphs collect a rolling minute of parent CPU and physical footprint while open. The app totals include associated helpers.
- **⌘Q requests a graceful quit of eligible selected apps when the main table has focus.** With no eligible selection, in search, or in the inspector, ⌘Q quits Pulse. ⌥⌘Q asks for confirmation before force quitting. A force quit can discard unsaved changes.
- Pulse uses macOS application-level quit requests for regular applications owned by the current user. System services, independent helpers, Pulse itself and protected apps have no termination actions. In a mixed selection the Quit button shows the eligible count. Pulse rechecks the bundle and process start time and waits for macOS to confirm exit. It never escalates a graceful request automatically.
- Click the gear in the overview or dashboard to select a 1, 2, 5 or 10 second refresh interval and choose menu bar indicators. The default is two seconds and CPU only. Turning off all indicators leaves a waveform icon.
- Close the dashboard to keep the menu bar running. Click the indicator for a compact view and **Open Dashboard** to return. If the item is hidden, check **System Settings → Menu Bar** for Pulse.
- A dash means a reading is unavailable or still needs a second sample. A stopped fan shows 0 rpm.

## Build and test

Use Xcode 16 or newer with its command-line tools selected. Open `Package.swift` in Xcode and choose the Pulse scheme on My Mac for development. For a standalone app with its icon and license, run from this directory on an Apple silicon Mac.

```sh
swift test
./Scripts/build.sh
open dist/Pulse.app
```

Run `./Scripts/test-management.sh --no-parallel` to include end-to-end graceful, multi-app and confirmed force quit tests. This script builds disposable local test applications. The tests verify each child identity before requesting termination.

The build script creates an optimized app by default. Pass `debug` for a debug bundle. Quit a running copy before rebuilding. To capture opt-in, local layout snapshots including real app names and resource use, run `PULSE_SNAPSHOTS="$PWD/.build" swift test --filter renderWindows`. The output is stored in the ignored build directory.

## How to read the numbers

- CPU is the busy fraction of all cores. App CPU uses the Activity Monitor convention of 100% per core, so a group can exceed 100%. The app list uses the physical footprint of accessible processes for the signed-in user. It groups running apps with descendants and helpers within their bundles. All Processes also lists services and protected processes, using dashes where access is restricted. Group totals cover available readings only. The bars compare app workloads within each column. The table samples no faster than every two seconds.
- CPU Time is cumulative processor time in hours, minutes and seconds. Idle wake ups are cumulative package idle wake ups. The CPU detail view samples core activity using Mach counters and reads cluster types by logical CPU ID. It requests a system-wide thread summary from the bundled macOS `top` utility at most every 30 seconds while open.
- **CPU Power** is the interval change in the kernel’s per-process CPU energy counter (`ri_energy_nj`) divided by elapsed time, expressed in mW or W. Apple’s Energy Impact score is unavailable. CPU power excludes other components and should not be compared directly to whole-system power.
- RAM uses binary GB and excludes file-backed and purgeable pages. Pressure comes from the kernel. Storage uses decimal GB on the startup data volume, with reclaimable space counted as available when macOS reports it. Disk capacity refreshes about every 30 seconds.
- GPU usage comes from the accelerator driver. CPU temperature averages available CPU thermal zones. Fan speed, temperature and power are read-only and hardware dependent. With multiple fans, the fastest appears on the dashboard and the tooltip lists all readings. Power uses the system total sensor with a battery system-load fallback. Health compares full charge capacity to design capacity and can differ from Apple's estimate. Hardware sensors and battery refresh no faster than every five seconds. Closing the dashboard suspends the disk, battery, sensor and app scans.
- GPU detail shows renderer and tiler activity where supported. CPU and GPU share unified memory. Per-process GPU activity and live CPU/GPU frequencies are omitted without a reliable reader. GPU-specific power and temperature depend on exposed sensors.
- Network rates use 64-bit counters on active Ethernet and Wi-Fi interfaces, excluding tunnel and loopback interfaces. No requests are sent to measure traffic.
- Local preferences include filters, sorts, visible columns and normal macOS window state. Search text, process lists and usage history are kept in memory.

## Reference

The [Stats project](https://github.com/exelban/stats) informed the monitoring implementation. Pulse adapts CPU temperature keys and the read-only AppleSMC protocol and uses the same approach to VM accounting. The [MIT notice](Resources/Stats-LICENSE.txt) is included in the repository and app bundle.
