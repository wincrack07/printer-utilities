# Development

## Build and test

Use Xcode with the macOS SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The app
requires macOS 14 or newer. PrinterKit and PrinterKitUI support macOS 13 or newer and have
no third-party dependencies.

| Command | What it does |
| --- | --- |
| `swift build` | Compiles the libraries |
| `make test` (`swift test`) | Runs the offline tests |
| `make build` | Generates `PrinterUtilities.xcodeproj` from `project.yml` and builds the Release app into `build/DerivedData` |
| `make apps` | `make build`, then copies the app to `build/Printer Utilities.app` and checks it (see below) |
| `xcodegen generate` | Generates the Xcode project to work in Xcode |

The Makefile runs XcodeGen from `/opt/homebrew/bin/xcodegen`; override it with
`make apps XCODEGEN=/path/to/xcodegen`. Edit `project.yml`, not the generated project. The
generated project and everything under `build/` and `.build/` stay untracked.

`make apps` builds one universal app (arm64 and x86_64) with an ad-hoc signature and the
hardened runtime, and fails unless `codesign --verify --strict` passes, both architectures
are present and the get-task-allow entitlement is absent. Bundles left in `build/` by
earlier versions of the project are removed.

## App icon

The icon's sources live in `docs/brand`:

| File | Use |
| --- | --- |
| `icon.svg` | 1024 px master, for every size from 64 px up |
| `32.svg`, `16.svg` | Simplified versions for 32 and 16 px |
| `monochrome.svg` | Black mark with transparent cutouts |
| `lockup.svg`, `lockup-dark.svg` (and PNGs) | Icon and name, for light and dark backgrounds |

The exported sizes are in `Apps/PrinterUtilities/Assets.xcassets/AppIcon.appiconset`, and
`docs/icon.png` is the 512 px copy the READMEs show. Export a new icon from these sources and
replace those files; nothing in the build draws it.

## Sample files

POS Printer Test's sample logos, Traditional receipts and sample texts are in
`Sources/POSTestCore/Resources/Samples`. They are original to this project; none comes from
the Windows tool's package. `Scripts/make-samples.swift` draws `Logo.bmp` (from
`docs/brand/monochrome.svg`) and `Pattern.bmp`, and writes `Traditional_58.jsp`,
`Traditional_76.jsp` and `Traditional_80.jsp`. `Characters.txt` and `Chinese.txt` are edited
by hand.

```sh
swift Scripts/make-samples.swift
```

## Settings

Both tools keep their own stores.

- POS Printer Test: `~/Library/Application Support/POS Printer Test/Printer.ini`. It also
  holds the connection bar's type, serial port, baud rate, flow control, printer IP and last
  USB printer. File › Import Printer.ini reads a file in the original program's format.
- G80 Utility: the `IP` key in the app's defaults,
  `~/Library/Preferences/io.clau.printer.utilities.plist`. The printer IP shown at launch
  comes from Printer.ini; edits are saved to both.
- Home: `HomePrinterFamilies` in the same defaults, the printer family chosen per printer
  (`usb:VID:PID:serial`, `tcp:host` or `serial:path` → `g80` or `pos`).
- Language: `AppLanguage` (`en`, `es`, or absent for System) and the app's own
  `AppleLanguages` in the same defaults, written by Settings (⌘,).

The app runs outside App Sandbox, with the hardened runtime and an ad-hoc signature, to
access USB and serial interfaces. There is no Windows runtime, driver installer or bundled
vendor executable.

## Launch flags and screenshots

The launch flags (`-tool`, `-tab`, `-console`, `-POSOpenSheet`, `-POSOpenWindow`,
`-settingsFile`) open a given tool, tab, sheet or window without sending anything; they
are listed in [architecture.md](architecture.md#one-window). The screenshots in
`docs/screenshots/app/` were taken this way, with a scratch Printer.ini passed through
`-settingsFile` and no printer attached. Use loopback or documentation addresses in
screenshots, and check that the Local IP picker does not show your own network address.

The Home screenshots (`home.png`) use a scratch Printer.ini set to Network on `127.0.0.1`,
light appearance and the G80 family given in the argument domain, so nothing is stored:

```sh
open -n "build/Printer Utilities.app" --args -settingsFile /tmp/Printer.ini \
  -NSRequiresAquaSystemAppearance YES -AppleLanguages "(en)" \
  -HomePrinterFamilies '{"tcp:127.0.0.1" = g80;}'
```

Do not click Find for a screenshot: it broadcasts on the local network.

## Further reading

- [architecture.md](architecture.md): targets, the shared connection gate, write paths,
  frames, USB auto-detection, firmware flashing.
- [first-hardware-test.md](first-hardware-test.md): the order to try the app on real
  printers.
- [PrinterKit.md](PrinterKit.md): examples and hardware limitations of the transport library.
- [specs/README.md](specs/README.md): the interoperability specifications.
