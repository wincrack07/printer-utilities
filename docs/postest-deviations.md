# POS Printer Test: deliberate deviations from the original

The macOS app sends the bytes given in `docs/specs/postest/SPEC.md`. This file lists every place where it behaves differently from the Windows tool (POS Printer Test V3.5C), and why. Row numbers refer to the checklist in `docs/postest-checklist.md`.

## Original bugs not reproduced (SPEC §7.3)

| # | Original bug | macOS behaviour | Symbol |
|---|---|---|---|
| 1 | The DCB was zeroed before `SetCommState`, so COM settings were never applied. | The serial port is configured through termios with the chosen baud rate, data bits, parity, stop bits and flow control (DTR on). | `POSSettings.serialConfiguration`, PrinterKit `SerialTransport` |
| 2 | The `[Port Name]` defaults were swapped (`Com Name=LPT1`, `Lpt Name=COM1`). | Defaults are `Com Name=COM1` and `Lpt Name=LPT1`. Values read from an existing file are kept as they are. | `POSSettings.init(ini:)` |
| 3 | The timestamp was appended as UTF-16 inside a byte stream. | `\r\n<date>\r\n` is encoded in the InputBox code page, like the content. | `PrintJobBuilder.job(timestamp:)` |
| 4 | The GS 8 L download buffer overflowed when the height was a multiple of 8. | The buffer is sized from the real data length. | `POSLogo.gs8LDownload` |
| 5 | The 76 black-mark print-start offset carried the cut offset's high byte. | Each offset is computed on its own. | `BlackMark.printStartUnits` |
| 6 | Barcode height was off by one: the combo index was sent instead of the shown value. | The value shown in the picker (1–255) is sent. | `POSCommand.barcodeTest(_:height:)` |
| 7 | Auto Set IP Save sent two uninitialised stack bytes (offsets 16–17). | Sends `00 00`. | `AutoIP.savePacket` |
| 8 | New ID on a COM/USB/LPT port aborted the app (`__report_rangecheckfailure`). | Sends the bytes the original built for that path: `1F 1B 1F 91 00 49 44 00 77` + the four ID octets. | `POSCommand.newIDOverPort` |
| 9 | The driver test called `EndDoc`/`DeleteDC` inside the copies loop. | The test page goes to CUPS as one job (`SpoolerPrinting.text`), or through the standard print panel (`NSPrintOperation`). | `DriverTestSheet`, `DriverTest` |
| 10 | Anti-tamper check: the dialog closed itself unless the title was exactly `POS Printer test V3.5`. | Not reproduced. | — |
| 11 | Hidden controls with no handler. | Hidden controls that had a handler are exposed: Raster Print (1D 76) in Advanced (row 80) and Test Print in Auto Set IP (row 144). The ones with no effect are omitted: Save bitmap data / Bin (row 104) and horizontal / vertical scan (row 113). | `RasterSheet`, `AutoIPSheet` |
| 12 | With printer type POS-76, the black-mark dialog opened from 80 Black Mark sent n = 0 for the cut offset and uninitialised stack bytes for the print start (@404c40 computes mm × 8 only for POS-58 and POS-80; `emu_blackmark.txt` ptype=1 captured `00 00` and `B6 50`). Rows 91–92. | The 80 Black Mark sheet sends mm × 8 for every printer type. The 76 formula is used only from 76 Black Mark. | `BlackMarkSheet(units: .standard)`, `BlackMark.cutOffsetUnits`, `BlackMark.printStartUnits` |

## Protocol choices

- **GS 8 L length (row 106).** By default the app keeps the original's `p = k + 9`. The NV Logo (1D 28) sheet has a visible **Standard Length (k+11)** toggle that sends the ESC/POS value instead. The choice is saved as `[Mac] GS8LStandardLength`. SPEC §7.2 item 2 explains why both exist.
- **Auto Set IP Search (row 140).** The original listened forever until Search was pressed again. The app sends `XP0001FIND` and collects replies for 3 seconds, removing duplicates by MAC address.
- **Set New IP across subnets (row 9).** The original changed the PC's network adapter through WMI when the printer was on another subnet. The app never touches the Mac's network settings. It reports the mismatch and offers **Send Anyway**, which retries only the operation that raised the warning: the transport, destination and requested IP fixed when it was sent. If the printer selection changed while the warning was open (for example a USB printer was attached and selected), nothing is sent and the status line says the printer changed.
- **Ping (row 11).** `ping -t` in a console becomes a sheet that sends ICMP echo requests once a second until it is stopped or closed.
- **Paper-low alarm (row 69).** The take-paper and alarm timeouts default to 10 s and 300 s. The original's defaults could not be read statically.

## Input leniency

- **HEX parser (rows 16, 20).** Tokens are scanned in pairs exactly like the original (`123` is `12 03`). Tabs also separate tokens; the original accepted only space, CR and LF and rejected a tab as an invalid character.

## Text encoding

The original used several Windows code pages. The app uses the **InputBox code page** (Advanced > Code Page, `[CodePage Select] CodePage`, default 936) everywhere text becomes printer bytes:

- the HEX toggle (originally fixed CP936) and the AutoSend payload (originally CP_ACP);
- QR text, Wi-Fi SSID and key, Bluetooth name and PIN, and queuing-ticket text (originally CP_THREAD_ACP);
- File > Save writes in the InputBox code page with CRLF line ends. File > Open reads UTF-8 first and falls back to the InputBox code page (originally CP_ACP).

The InputBox code page list only shows the Windows code pages that macOS can encode (`WindowsCodePage.supported`). The full list of 139 is kept for INI round trips.

## Platform changes

- **No LPT (rows 1, 3).** macOS has no parallel ports. A stored `Port Select=0` loads as NET. The LPT name stays in the INI so a Windows file round-trips unchanged.
- **COM** lists `/dev/cu.*` devices instead of COM1–COM255. Serial options macOS cannot set are disabled: 4 data bits, mark and space parity, and 1.5 stop bits.
- **USB** uses PrinterKit's IOKit transport. The original's Fix/Random USB choice maps to the app's USB picker: one fixed device (location ID + interface, saved as `[Mac] USBLocation`), or **Any printer** (First Available). The Fix USB / Random USB printer commands (rows 63–64) stay in Advanced.
- **Connection lifetime.** NET opens one TCP connection per write, like the original. COM and USB stay open between sends and close after 5 seconds idle, so other apps can use the port. Closing the main window stops AutoSend and Net Monitor and closes the port.
- **One send at a time (rows 16, 22–24, 100–103).** Every send waits for the previous one to finish, in the order it was made, so AutoSend ticks never land inside a multi-step download from another window. The original's AutoSend thread wrote to the port alongside the dialogs. As in the original, Print is disabled while AutoSend runs; a Print request from the menu is refused with a status message.
- **Driver Print (rows 155–157).** The GDI test page becomes a CUPS text job to the chosen queue, or the standard macOS print panel.
- **QR preview (row 120).** Made with PrinterKit `QRCodeImage` instead of the missing `EnCodeQr.dll`. Only the preview changes; the printed QR still uses the printer's GS ( k commands.

## Sample files

The original's sample files are not redistributed. The app bundles original files in the same formats and roles, written by `Scripts/make-samples.swift` or by hand (`Sources/POSTestCore/Resources/Samples`):

- **Traditional (rows 2, 29).** `Traditional_{58,76,80}.jsp` are raw ESC/POS with Big5 text, a receipt for an invented shop instead of the original's test page. They send the same command sequence in the same order: ESC @, FS ! double size with ESC a centred for the title, FS ! / ESC a back to normal, FS . with a single-byte character table (now 20–FF in rows of 16), FS & with Traditional Chinese lines, ESC a centred and ESC ! double width for the closing line, six feeds, then `1D 56 20 1B 40`. Only the text and line feeds between those commands differ. The button still appends the main cut.
- **Logo samples (rows 97, 105).** `Logo.bmp` (the app's mark, 172 × 172) and `Pattern.bmp` (a print-quality test pattern, 384 × 96) replace `POS.bmp` and `Rabit.bmp`. Both are 1-bit Windows BMPs.
- **Sample texts.** `Characters.txt` tests the accented letters and symbols of Spanish, Portuguese, French and German; `Chinese.txt` is Simplified Chinese for GBK output. They replace `Sample1.jsp` (an ASCII receipt) and `Sample2.jsp` (GBK company text). The original's empty `Sample.jsp` has no counterpart.

## Interface changes

- **Language (rows 34, 49).** The English / 中文 button and menu are replaced by the system language. The app ships English and Spanish in `Apps/PrinterUtilities/Localizable.xcstrings`.
- **Help > Printer Help (row 50)** had no handler and is omitted. **About** is the standard macOS About panel.
- **Menus.** File > New / Open / Close / Save / Save As / Print use the standard macOS menu items. Select All and Quit come from the standard Edit and app menus. The original's Advanced and Logo menus are combined into one **POS Printer Test** menu. Each File and POS Printer Test command shows the POS tool first.
- **Net Monitor host.** The window shows the IP it is polling. Changing the monitor IP in Net Settings while it runs stops it with "The monitor IP changed. Monitoring stopped."; Start polls the new IP. Stop shows the monitor stopped at once; a Start that follows begins polling only after the previous loop has closed its connection, and nothing from the previous loop changes what the window shows. Its polls go to the traffic log.
- **Windows and sheets.** Advanced and Net Monitor are separate windows. Every other dialog is a sheet. "Back" buttons become **Done** (⎋). The Net Settings fields save as you type, so the original's Enter-to-commit (row 159) is not needed.
- **One app (rows 1–15).** POS Printer Test is a tool in the Printer Utilities window, next to G80 Utility. Port, USB printer, serial port, baud, flow control and printer IP are in the shared connection bar; they are still stored in Printer.ini. The printer type and the network tools (Local IP, Connect, Ping, Net Monitor, Auto Set IP, New IP, DHCP, New ID) stay in the POS panel. The traffic log is the shared hex console.
- **USB selection.** A USB printer is selected automatically when it is plugged in, from its descriptors only. With USB chosen and no printer selected, sends are refused with "Select a port first" instead of going to whichever printer is first; pick **Any printer** for the original's First Available. Any printer resolves to one printer when a command or AutoSend starts and stays pinned to it; unplugging that printer stops AutoSend with a message, and AutoSend never moves to another printer.
- **Fixed destination.** Each command keeps the printer it was accepted for. While a send runs or waits, or AutoSend runs, the connection bar, File › Import Printer.ini and Port Settings are disabled; if the selection still changes, the waiting command is refused with "The printer selection changed before this command was sent. Nothing was sent." Importing a Printer.ini whose USB location names a printer that is not connected keeps the current USB choice and says so.
- **Shared gate.** Sends wait for G80 Utility's actions, and are refused with a status message while G80 runs a status monitor, timed send or firmware flash, or while the hex console is connected. While AutoSend runs, G80 Utility is refused the same way. Before a G80 action, the USB or serial port POS keeps open between sends is closed. Net Monitor, Ping, Connect, Auto Set IP search and Driver Print do not use the selected port and are not gated; Auto Set IP's Test Print is, and it waits in the POS send queue so it never lands inside a multi-step transfer.
- **Port Settings (dialog 132).** Data bits, parity, stop bits, connect timeout and monitor IP are saved in a `[Mac]` section of Printer.ini. The original kept some of them only in memory.
- **DIP switches (rows 125–127).** The switch byte is stored in `[SET]` only after the printer accepted the send. The original wrote it before sending (@40a190), even when the send failed.
- **2D barcode (row 124).** The sheet opens with the ECC level and module size stored in Printer.ini (7% and 7 by default). The original always opened at 7% and 7 and only wrote the values.
- **Auto Set IP.** The device list shows the port as a column. As in the original, Save ignores it.
- **Confirmation.** Every command that changes a setting stored in the printer, or erases stored data, asks first, naming the value and the destination printer: Restore Factory, Set New IP, New ID, DHCP Open/Close, delta, printer code page, buzzer, P76 density, black mark sensitivity, baud rate, USB mode, USB serial number, DIP switches, cut beep, paper width, close-lid behaviour, density, sound and light alarm, printer language, replay, black mark on/off and lengths, paper saving, queuing ticket set/off, NV logo download/clear, Net and Wi-Fi settings, Bluetooth settings and Auto Set IP Save. The confirmation is fixed when it opens: the values, the destination and the bytes' printer cannot change before the user confirms, and a command whose printer changed meanwhile is refused with nothing sent. A USB printer is named with its serial number, or its USB location when it has none, so two printers of the same model can be told apart. Auto Set IP's Save names the MAC and IP of the device selected in its table, which is where the packet goes, and the values it sends. The original sent all of these on one click. Print and test actions (print, cut, drawer, barcode and 2D barcode test prints, Print H, Print Code Page, self-test, black mark feed tests) still run on one click.
- **Nothing is sent at launch.** Settings load from `~/Library/Application Support/POS Printer Test/Printer.ini`. File > Import / Export Printer.ini reads and writes Windows Printer.ini files (GBK or UTF-8).

## Spec corrections found during implementation

- The UPC-E barcode test label is `UPC_E 01234505`, as the bytes in the binary say (SPEC §3.1 now agrees; an earlier draft showed `0123450`).
- In Chinese mode, the Auto Set IP Test Print text is `欢迎使用自动IP设置\n` (GBK).
