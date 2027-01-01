<div align="center">

<img src="docs/icon.png" width="128" alt="Printer Utilities icon">

# Printer Utilities

**Setup and test tools for POS receipt printers, native on the Mac.**

G80 Utility and POS Printer Test, two Windows programs that ship with these printers,
rebuilt as one macOS app that finds a USB printer as soon as you plug it in.

[Español](README.es.md)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-1d1d1f?logo=apple&logoColor=white)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-3562f5)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)
[![CI](https://github.com/wincrack07/printer-utilities/actions/workflows/ci.yml/badge.svg)](https://github.com/wincrack07/printer-utilities/actions/workflows/ci.yml)

</div>

![Home, with a printer's jobs in cards](docs/screenshots/app/en/home.png)

**Not tested on a real printer yet.** Every command the app sends was checked against the
original Windows programs, by reading them and by automated tests, but no printer has been
connected to this app so far. If you try it, please [report what happened](#contributing).

Receipt printers like the Gainscha G80 come with configuration and test programs that run
only on Windows. To change a setting, load a logo or update the firmware from a Mac, you
needed a Windows PC or a virtual machine. Printer Utilities does the same jobs natively:
it talks to the printer over USB, serial or the network, with no Windows runtime, driver
or vendor program involved.

> [!NOTE]
> Printer Utilities is an independent project. It is not affiliated with, endorsed by or
> sponsored by Gainscha or any other printer maker. Product and company names belong to
> their owners and are used only to say which printers and programs this app works with.

> [!WARNING]
> This app has not been tested on real hardware. Writing stored settings or flashing
> firmware can leave a printer unusable if something goes wrong. Use it at your own risk,
> and do not flash firmware on a printer you cannot afford to lose.

## Highlights

- **Home for everyday jobs.** The app opens on Home: the printer, then one card per job.
  See and set the IP address, find printers on the network, turn the beeper on or off,
  pick a character set by language and print a sample, set paper width and density, and
  print a test page, cut or open the drawer. Home uses the same commands as the two tools.
- **The original tools under Advanced.** G80 Utility and POS Printer Test, unchanged, sit
  under Advanced in the sidebar. All three share one connection bar and one traffic console.
- **USB auto-detection.** When you plug in a USB printer, the app selects it, switches to
  USB and picks the commands that fit: G80 Utility's for a Gainscha G80, POS Printer
  Test's for anything else. Home asks once when it cannot tell. Unplugging stops whatever was using that printer, and plugging the same
  printer back in selects it again. Detection only reads USB descriptors; it never opens
  the printer or sends a byte.
- **Four ways to connect.** USB, serial (port, baud rate and flow control), the network
  (raw TCP on port 9100), and a search that finds printers on the local network by UDP
  broadcast (Auto Set IP).
- **G80 Utility.** Send text or hex, once or on a timer. Read and write the printer's
  stored settings: network, code page, print speed and density, cutter, beeper, DIP
  switches and more. Download, print and erase NV logos. Read the counters, live status,
  Wi-Fi and Bluetooth names. Run self-tests and cuts, set the serial number, import and
  save settings files.
- **POS Printer Test.** Print up to three text or hex pages, with repeats, numbering and
  timestamps, or send them in a loop (AutoSend). Cut paper, open the cash drawer, print a
  self-test page, restore factory settings. Set a network printer's IP address, ID and
  DHCP, ping it and watch its status (Net Monitor). An Advanced window adds code pages,
  barcodes and QR codes, NV logos and raster images, DIP switches, black mark, Wi-Fi,
  Bluetooth, queuing tickets and paper saving. Driver Print sends a test page through a
  macOS print queue.
- **Confirmation before every stored write.** Commands that change a setting kept in the
  printer ask first. The question names the printer it goes to and, where there is one,
  the value being written.
- **Firmware update over HID.** G80 firmware goes to the printer's bootloader (USB HID).
  HEX files are checked before flashing: bad checksums, short records, overlapping,
  out-of-order or sparse data are refused with the line number.
- **English and Spanish.** The interface follows the system language, or the one chosen
  in Settings (⌘,).
- **Traffic log.** A hex console shows every byte sent and received, with timestamps.
- **Never sends on its own.** The app starts disconnected and sends nothing until you click.

## A look around

### Home

Home shows the selected printer and a card per job: Network, Beep, Characters, Paper and
cutting, and Test. A card only shows the controls the printer has a command for. For a G80,
**Read settings** fills in the current values, and each change is read back. Every change
to a stored setting asks first, naming the printer and the value. What each card sends is
listed in [docs/home.md](docs/home.md).

### Advanced: two tools, one connection bar

Pick a tool under Advanced in the sidebar and a connection at the top: USB, Serial or
Network. POS Printer Test keeps its network tools (Connect, Ping, Net Monitor, Auto Set IP) next to
the printer type.

![POS Printer Test's main window](docs/screenshots/app/en/pos-main.png)

### Counters, status and tests

G80 Utility's Printer Statistics tab reads the feed, print, cut, head-open and paper-out
counters, the power supply and head temperature, and runs the printer's built-in tests.

![G80 Utility's Printer Statistics tab](docs/screenshots/app/en/g80-4-statistics.png)

### Firmware

The Firmware Upgrade tab waits for the printer's bootloader to appear as a USB HID device,
parses the file and only then enables flashing. Quitting and closing the window are refused
while a flash runs.

![G80 Utility's Firmware Upgrade tab](docs/screenshots/app/en/g80-5-firmware.png)

### Advanced settings

POS Printer Test's Advanced window holds the less common commands: code pages, barcodes,
logos, DIP switches for 58, 76 and 80 mm printers, buzzer, density and black-mark
sensitivity. Each opens its own sheet.

![POS Printer Test's Advanced window](docs/screenshots/app/en/pos-advanced.png)

### Hex console

The console opens below either tool. It logs the traffic of both tools and can send raw
hex to the selected printer.

The log stays in memory (the last 5,000 entries) until you clear it or quit; it is saved
only when you copy rows. It holds every byte sent to and read from a printer, except:

- POS writes that carry a Wi-Fi key, a Bluetooth PIN or a Wi-Fi command with a password
  (Wi-Fi Set, Set All, Bluetooth): the row shows their length and
  “bytes not shown: they hold a password or key”;
- G80's Wi-Fi password, written or read: that exchange is not logged at all.

Check what you copy before you share it: anything else typed into a command, such as an
address or a network name, is there as sent.

![The hex console below POS Printer Test](docs/screenshots/app/en/pos-console.png)

More screenshots of every tab and sheet, in English and Spanish, are in
[docs/screenshots/app](docs/screenshots/app/).

## Install

There is no download yet: build the app from source.

Requirements:

- macOS 14 or newer to run the app.
- Xcode with the macOS SDK. The package declares Swift tools 5.9; development uses Xcode 27.3.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to generate the Xcode project:
  `brew install xcodegen`.

```sh
git clone https://github.com/wincrack07/printer-utilities.git
cd printer-utilities
make apps
open "build/Printer Utilities.app"
```

`make apps` generates the Xcode project, builds a Release app for both Apple silicon and
Intel (arm64 and x86_64) with an ad-hoc signature and the hardened runtime, and copies it
to `build/Printer Utilities.app`. It fails unless the signature passes
`codesign --verify --strict`, both architectures are present and the debugger entitlement
(get-task-allow) is absent. The Makefile looks for XcodeGen in `/opt/homebrew/bin`; on an
Intel Mac run `make apps XCODEGEN=$(which xcodegen)`.

### Opening it on another Mac

The app is not signed with a Developer ID certificate and not notarized, so Gatekeeper
blocks it on any Mac other than the one that built it. To open it there, either:

- try to open it once, then go to System Settings › Privacy & Security and click
  **Open Anyway**, or
- remove the quarantine attribute before opening it:

  ```sh
  xattr -dr com.apple.quarantine "Printer Utilities.app"
  ```

Distributing it without these steps needs a Developer ID Application certificate and
notarization with Apple.

## Connections

| Connection | What it needs |
| --- | --- |
| USB | A printer that shows up as a USB printer-class device. If opening it fails because macOS's printing system holds it, remove the printer in System Settings › Printers & Scanners or let its print jobs finish, then try again. |
| Serial | A USB-serial adapter or built-in port that appears as `/dev/cu.*`. Choose baud rate and flow control in the connection bar. |
| Network | The printer's IPv4 address. Printing uses TCP port 9100; Net Monitor and Set IP / New ID use port 4000. macOS asks once for permission to reach devices on the local network. |
| Auto Set IP | Sends a UDP broadcast on the local network to find printers, then sets the chosen printer's address. Uses the same Local Network permission. |
| Firmware (G80) | The printer in bootloader mode, which appears as a USB HID device with vendor ID 28E9 and product ID 028B. |
| Driver Print | A print queue for the printer in System Settings › Printers & Scanners. |

The app runs outside the App Sandbox so it can open USB and serial devices directly.
Serial ports and network printers are never selected automatically; only USB printers are.
Where each tool stores its settings is described in [docs/development.md](docs/development.md#settings).

## How it was built

The app reimplements the two Windows programs from a static interoperability analysis.
G80 Utility (a .NET program) was decompiled and read; POS Printer Test (a native program)
was disassembled and read, and some of its send routines were run in a CPU emulator with
Windows calls stubbed out, to capture the exact bytes they produce. Neither program was run
on Windows and no printer was contacted. The resulting specifications are in
[docs/specs](docs/specs/README.md), and every control of the originals is mapped to the app
in checklists: [G80 Utility](docs/g80-checklist.md) and
[POS Printer Test](docs/postest-checklist.md), with deliberate differences listed in
[G80 deviations](docs/g80-deviations.md) and [POS deviations](docs/postest-deviations.md).
No vendor programs, artwork or decompiled source code are in this repository. The sample
files POS Printer Test bundles (the two logos in its Samples menu, the receipts the
Traditional button prints, two sample texts) are original to this project and stand in for
the ones the Windows tool ships with.

## Project layout

| Path | Contents |
| --- | --- |
| `Apps/PrinterUtilities` | The app: window, sidebar, connection bar, console, settings, launch flags; Home views in `Home/`, G80 Utility views in `G80/`, POS Printer Test views in `POS/` |
| `Sources/PrinterKit` | Transports (USB printer class, HID, serial, TCP, UDP, CUPS), codecs, ESC/POS, imaging, traffic log |
| `Sources/PrinterKitUI` | Shared SwiftUI views: connection, hex console, confirmed buttons |
| `Sources/G80Core` | G80 protocol, parameters, firmware updater |
| `Sources/POSTestCore` | POS commands, send queue, Printer.ini, network tools |
| `Sources/UtilitiesCore` | The connection gate shared by both tools, USB auto-detection, tool suggestion |
| `Sources/PrinterUtilitiesModel` | The app's models, kept out of the views so tests can drive them; Home's in `Home/` |
| `Tests/` | One test target per library |
| `docs/` | Architecture, specifications, checklists, screenshots; icon and logo sources in `brand/` |
| `Scripts/make-samples.swift` | Draws the sample logos and writes the sample receipts |

[docs/architecture.md](docs/architecture.md) explains how the two tools share one printer,
and [docs/PrinterKit.md](docs/PrinterKit.md) shows how to use the transport library on its
own. Build commands, settings files and launch flags are in
[docs/development.md](docs/development.md).

## Tests

```sh
swift test      # or: make test
```

The tests use fixtures, mock transports and loopback network connections only. They never
open an attached device or submit a print job. The tests are in five targets
(PrinterKitTests, G80CoreTests, POSTestCoreTests, UtilitiesCoreTests and
PrinterUtilitiesModelTests); `swift test` prints the current count. [CI](.github/workflows/ci.yml) runs them on macOS for every
push and pull request to `main`.

## Contributing

The most useful contribution right now is a report from a real printer. Open an
[issue](https://github.com/wincrack07/printer-utilities/issues) with:

- the printer's make, model and firmware version (from a self-test page, if it prints one);
- the connection (USB, serial adapter, network) and your Mac and macOS version;
- the commit you built;
- what you did, what you expected and what the printer did;
- the hex console's traffic for that action (select the rows and copy them);
- for setting changes, the values read before and after.

Please start with read-only actions (reading settings, counters and status) and printing
before you write settings, and do not flash firmware unless you can recover the printer.
[docs/first-hardware-test.md](docs/first-hardware-test.md) lists the steps in order, from
safest to riskiest, and what to write down at each one.

Bug fixes and pull requests are welcome too. Run `swift test` before opening one; read
[docs/architecture.md](docs/architecture.md) before changing how connections work, and
[AGENTS.md](AGENTS.md) for the project's conventions.

## License

[MIT](LICENSE) © 2026 Julio Saldaña
