<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.png">
    <img alt="Printer Utilities for macOS connects to receipt printers over USB, serial or the network." src="assets/banner-light.png" width="100%">
  </picture>
</p>

<p align="center">
  <img alt="macOS 14 or newer" src="https://img.shields.io/badge/macOS-14%2B-f1b82d?style=flat-square&labelColor=2b1b0f">
  <img alt="Swift 5.9" src="https://img.shields.io/badge/Swift-5.9-dce7f5?style=flat-square&labelColor=2b1b0f">
  <img alt="Universal for Apple silicon and Intel" src="https://img.shields.io/badge/universal-arm64%20%2B%20x86__64-fdfcfa?style=flat-square&labelColor=2b1b0f">
  <img alt="English and Spanish" src="https://img.shields.io/badge/languages-EN%20%C2%B7%20ES-dce7f5?style=flat-square&labelColor=2b1b0f">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-f1b82d?style=flat-square&labelColor=2b1b0f"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.es.md">Español</a>
</p>

<p align="center">
  <b>Set up and test receipt printers with G80 Utility and POS Printer Test in one native Mac app.</b>
</p>

```bash
git clone https://github.com/wincrack07/printer-utilities.git
cd printer-utilities
make apps
open "build/Printer Utilities.app"
```

Build from source with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). There’s no prebuilt download yet.

**The [automated tests](https://github.com/wincrack07/printer-utilities/actions/workflows/ci.yml) pass. Nobody has tried the app on a real printer yet.** Start with [the first hardware test](docs/first-hardware-test.md). Saving settings or flashing firmware can leave a printer unusable. Downloading NV logos can replace every logo on it.

---

## ✦ What it does

Receipt printers like the Gainscha G80 ship with Windows-only utilities. Printer Utilities rebuilds G80 Utility and POS Printer Test in Swift and SwiftUI. You can talk to the printer directly from a Mac without a Windows PC, a virtual machine, a printer driver or the vendor’s software.

|   |   |
|---|---|
| **Home** | The app opens here, disconnected. It sends nothing until you click. Each card uses the same commands as the full tools and shows only the controls available for the selected printer. |
| **Network** | Find printers on the local network, check the connection and change the IP address. Read the current address on a G80 or set DHCP on a POS printer. |
| **Beep** | Enable or disable the beeper and the beep that sounds when the paper is cut. |
| **Characters** | Pick a character set by language and print a sample. |
| **Paper and cutting** | Set paper width, print density and automatic cutting. |
| **Test** | Print a test page, cut the paper or open the cash drawer. |
| **Advanced** | Open either full tool in the sidebar. Both share the connection bar and hex console with Home. |
| **Language** | Follow the system language or choose English or Spanish in Settings (⌘,) and relaunch. |

On a G80, **Read settings** fills in the cards. Home reads each change back. A POS printer can’t report those settings back, so Home shows the value sent. [Home’s command list](docs/home.md) covers each card.

## ✦ See it

<table>
<tr>
<td width="50%"><b>Home</b><br><img src="docs/screenshots/app/en/home.png" alt="The selected printer above five cards for everyday jobs"></td>
<td width="50%"><b>POS Printer Test</b><br><img src="docs/screenshots/app/en/pos-main.png" alt="Text and hex pages with the network tools beside the printer type"></td>
</tr>
<tr>
<td width="50%"><b>G80 Utility · Printer Statistics</b><br><img src="docs/screenshots/app/en/g80-4-statistics.png" alt="Printer counters, power supply, head temperature and built-in tests"></td>
<td width="50%"><b>G80 Utility · Firmware Upgrade</b><br><img src="docs/screenshots/app/en/g80-5-firmware.png" alt="USB bootloader and firmware file selection"></td>
</tr>
<tr>
<td width="50%"><b>POS Printer Test · Advanced</b><br><img src="docs/screenshots/app/en/pos-advanced.png" alt="Controls for barcodes, logos, DIP switches and paper settings"></td>
<td width="50%"><b>Hex console</b><br><img src="docs/screenshots/app/en/pos-console.png" alt="The shared traffic log and hex input below POS Printer Test"></td>
</tr>
</table>

**G80 Utility** sends text or hex once or on a timer. Read and write network settings, code page, speed, density, cutter, beeper and DIP switches. Import or save a settings file, set the serial number, read Wi-Fi and Bluetooth names, and download, print or erase NV logos.

Check live status or open **Printer Statistics** for supply voltage, head temperature, paper feed, printed lines and cuts. The counters also show how often the print head was opened or the paper ran out. You can also run a self-test or set the number of cuts for **Continuous cutting**.

**POS Printer Test** prints up to three pages of text or hex. Repeat them, add numbers and timestamps or loop with **AutoSend**. Cut the paper, open the drawer, print a self-test or restore factory settings. Next to the printer type you’ll find **Connect**, **Ping**, **Net Monitor** and **Auto Set IP**. Check the printer’s status with **Net Monitor** or change its IP address, ID and DHCP setting.

Its **Advanced** window opens a separate sheet for each job. These include code pages, barcodes and QR codes, NV logos, raster images, DIP switches for 58, 76 and 80 mm printers, buzzer, density, black mark sensitivity, Wi-Fi, Bluetooth, queue tickets and paper saving.

[See every tab and sheet in English and Spanish](https://github.com/wincrack07/printer-utilities/tree/main/docs/screenshots/app).

## ✦ Connections

Choose **USB**, **Serial** or **Network** in the top bar. The app runs outside the App Sandbox for direct USB and serial access. Only USB printers are selected automatically.

|   |   |
|---|---|
| **USB** | Plug in a USB printer-class device. If macOS is using it, let print jobs finish or remove the printer in System Settings › Printers & Scanners and try again. |
| **Serial** | Pick a built-in port or USB-to-serial adapter listed as `/dev/cu.*`. Set the baud rate and flow control in the bar. |
| **Network** | Enter the printer’s IPv4 address. Printing uses raw TCP on port 9100. POS Printer Test uses port 4000 for Net Monitor, Set New IP and New ID. |
| **Auto Set IP** | Find printers by UDP broadcast, then set the address of the one you choose. Discovery and direct network connections share the Local Network permission macOS requests once. |
| **Driver Print** | Send a test page through a macOS print queue set up in Printers & Scanners. |
| **G80 firmware** | The printer’s bootloader appears as a USB HID device with vendor ID `28E9` and product ID `028B`. |

**USB detection** reads descriptors without opening the printer or sending a byte. When idle, the app switches to USB and selects the printer you plug in. Home uses G80 Utility commands for a Gainscha G80 and POS Printer Test commands for other receipt printers. If it can’t tell, it asks and remembers your choice. Unplugging stops work on that printer. Plug the same one back in and the app selects it again.

## ✦ Stored settings, logos and firmware

**Check the printer name before you confirm.** The app asks before changing a stored setting. It shows the printer and, when applicable, the new value. Use the app at your own risk.

- **NV logos.** Make sure you have a copy of the existing logos first. A download can replace all of them. Use one connection and leave the printer on until the transfer finishes.
- **G80 firmware.** Only flash a spare printer you can recover, with firmware for that exact model. **Firmware Upgrade** waits for the bootloader and checks the HEX file. It rejects bad checksums, short records, overlaps, gaps and out-of-order data and shows the line number. You can’t close the window or quit during a flash.
- **Interrupted transfers.** If a logo frame or firmware transfer fails after sending starts, the app [quarantines the printer](docs/architecture.md#quarantine). It blocks sends to **all printers**, even after relaunch. Switch the affected printer off and on, then click **Restarted** in the bar. Queued and repeating jobs won’t resume on their own.

## ✦ Hex console

Open the console below either tool to send raw hex to the selected printer. It logs the bytes both tools send and receive, with timestamps. The last 5,000 entries stay in memory until you clear the log or quit. The app only exports the rows you copy.

- POS Printer Test shows the byte count and hides the data for writes carrying a Wi-Fi key, password or Bluetooth PIN, including **Wi-Fi Set**, **Set All** and **Bluetooth**.
- G80 Utility omits the entire exchange when reading or writing the Wi-Fi password.

Check the rows before sharing them. Addresses, network names and other text entered in commands can appear exactly as sent.

## ✦ Build and test

The app runs on macOS 14 or later. Use Xcode with the macOS SDK and XcodeGen. Development uses Xcode 27.3. [Package.swift](Package.swift) declares Swift tools 5.9.

```bash
swift test
make apps
```

**`swift test`** (or `make test`) uses fixtures, mock transports and loopback connections. It never opens an attached device or submits a print job. The output gives the current total across `PrinterKitTests`, `G80CoreTests`, `POSTestCoreTests`, `UtilitiesCoreTests` and `PrinterUtilitiesModelTests`. [CI](.github/workflows/ci.yml) runs them on macOS for every push and pull request to `main`.

**`make apps`** generates the Xcode project and copies the Release build to `build/Printer Utilities.app`. It uses ad-hoc signing and the hardened runtime. The build fails if `codesign --verify --strict` fails, either architecture (arm64 or x86_64) is missing or the debugger entitlement (`get-task-allow`) is present.

The [Makefile](Makefile) looks for XcodeGen in `/opt/homebrew/bin`. On an Intel Mac, use `make apps XCODEGEN=$(which xcodegen)`.

<details>
<summary><b>Opening the app on another Mac</b></summary>

The app has no Developer ID Application signature or Apple notarization. Gatekeeper may block a transferred copy. Only open a build you trust and have verified.

- On macOS 14, right-click the app in Finder and choose **Open**, then confirm.
- [Starting with macOS 15](https://developer.apple.com/news/?id=saqachfa), try opening it once, then go to System Settings › Privacy & Security and choose [Open Anyway](https://support.apple.com/en-us/102445).

For a build you made and verified yourself, you can also remove the app’s quarantine attribute. Run this command in the folder that contains the app.

```bash
xattr -dr com.apple.quarantine "Printer Utilities.app"
```

Distribution without these steps requires a Developer ID Application certificate and Apple notarization.

</details>

## ✦ How it was built

The [interoperability specifications](docs/specs/README.md) come from reading the decompiled .NET code of G80 Utility and the disassembly of the native POS Printer Test. A CPU emulator ran selected POS send routines with simulated Windows calls to capture the exact bytes. Neither program ran on Windows during the analysis. No printer was connected. Each command was checked against the originals by inspection and automated tests.

| Tool | Original controls | Intentional differences |
|---|---|---|
| G80 Utility | [Checklist](docs/g80-checklist.md) | [G80 deviations](docs/g80-deviations.md) |
| POS Printer Test | [Checklist](docs/postest-checklist.md) | [POS deviations](docs/postest-deviations.md) |

**Printer Utilities is independent.** Gainscha and other printer makers have no affiliation with the project and do not endorse or sponsor it. Company and product names belong to their owners and identify the printers and tools involved.

The repository includes no vendor binaries, firmware, artwork, sample files or decompiled source. The two logos in **Samples**, the receipts printed by **Traditional** and the two sample texts were created for this project.

[MIT license](LICENSE) © 2026 Julio Saldaña.

## ✦ Contributing

A report from a real printer would help most. Follow the [first hardware test](docs/first-hardware-test.md) in order. Read settings, counters and status first, then try a short print before saving any changes. Stop at the first surprise and [open an issue](https://github.com/wincrack07/printer-utilities/issues) with the following details.

- Printer make, model and firmware version from its self-test page, if available.
- Connection or adapter, Mac model, macOS version and the commit you built.
- Steps, expected result and what the printer actually did.
- Relevant rows copied from the hex console, with private details removed.
- Values read before and after any setting change.

Fixes and pull requests are welcome. Run `swift test` before opening a pull request. Read [AGENTS.md](AGENTS.md) for conventions and [the architecture guide](docs/architecture.md) before changing how the tools share a printer.

[Development](docs/development.md) covers builds, [settings files](docs/development.md#settings) and launch flags. [PrinterKit](docs/PrinterKit.md) shows how to use the transport library on its own.

<details>
<summary><b>Files</b></summary>

```text
Apps/PrinterUtilities/          window, sidebar, connection bar, console, settings and launch flags
├── Home/                       everyday jobs
├── G80/                        G80 Utility views
└── POS/                        POS Printer Test views
Sources/
├── PrinterKit/                 USB printer class, HID, serial, TCP, UDP, CUPS, codecs, ESC/POS, imaging and traffic log
├── PrinterKitUI/               shared SwiftUI connection bar, hex console and confirmation buttons
├── G80Core/                    G80 protocol, parameters and firmware updater
├── POSTestCore/                POS commands, send queue, Printer.ini and network tools
├── UtilitiesCore/              shared connection gate, USB detection and tool suggestions
└── PrinterUtilitiesModel/      models tested separately from views, including Home/ for the cards
Tests/                          five library test targets
Scripts/make-samples.swift      draws the sample logos and writes the receipts
docs/                           architecture, specs, checklists and screenshots
└── brand/                      icon and logo sources
assets/                         README banners, their source and rendering script, and footer logo
```

</details>

---

<p align="center">
  <a href="https://juliosaldana.com"><img src="assets/made-by.png" width="56" alt="Julio Saldaña logo"></a><br>
  <sub>Made by <a href="https://juliosaldana.com"><b>Julio Saldaña</b></a> · <a href="LICENSE">MIT</a></sub>
</p>
