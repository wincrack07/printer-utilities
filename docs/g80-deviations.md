# G80 Utility deviations from the original

The macOS app keeps the original's packets byte for byte. This file lists every deliberate difference in behavior. IDs refer to the [function checklist](specs/g80/SPEC.md#function-checklist). Coverage is in [g80-checklist.md](g80-checklist.md).

## Defects not reproduced

| Original defect | macOS behavior | IDs |
| --- | --- | --- |
| Ethernet gating bug. The success probe is skipped, so a TCP action can run on a stale flag, and a green light only means a send was attempted. | Gated actions on every link send `1F 1B 10 04 00` first and look for the echo `1F 1B 1F 48 46 10 04 00` anywhere in the nine-byte reply, like the original's Contains. Serial and USB stop when it is missing. Ethernet, which the original did not gate, still sends after a timeout or a missing echo and shows a warning in the status bar. The USB exemptions for print logo, code page print and continuous cutting are kept. A light turns green only after the action succeeds. | G014 |
| Read races. Readers spin on `isReceiveData` and can skip parsing a buffer that has already been published. Serial reads can publish a zero-filled tail after an exception. | Each link is owned by one `Session` actor. Reads are exact-length and fail on a short reply. A second action on a busy session is rejected, never interleaved. | G014, G037, G119, G128 |
| Handle leaks. `closeHandle` sets the USB handle to −1 before closing it. A failed probe can leave a handle open. The HID stream never closes its handle. | Every transaction closes its link on success, failure and cancellation. Timers keep one link open and close it when they stop. | G014, G034, G161 |
| Unbounded waits. USB `GetOverlappedResult(true)` and the blocking TCP `Receive` have no deadline. Monitor and interval timers can queue ticks while the UI is blocked. | Reads time out after 500 ms on serial and 2 s on USB and TCP. Writes time out after 10 s plus 1 s per 900 bytes. Both timers share one loop that never queues ticks. A running action can be cancelled; a flash only before its first write to the bootloader. | G014, G033, G165 |
| Ethernet timed send requests 9 bytes after each write. | The tick drops stale input and writes. Print data has no reply, so waiting for one would stop the timer. | G033 |
| Culture-dependent parsing and formatting. Voltage uses `ToString`. The interval parses blank as 0, and pasted or nonpositive values can throw. | Numbers are parsed from ASCII digits only. The interval accepts a positive 32-bit millisecond count and is checked before the timer starts. Voltage and temperature are formatted for display only. | G032, G128 |
| Substring reply matching. `setParaColumn` looks for any key anywhere in the reply, so one value can update a different field or index out of range. | A reply must have the exact length and carry the requested key in its 8-byte header. It updates only the field that was requested. | G037–G066 |
| Code page reply matching by substring. ID 55 selects `255:Thai` and ID 72 selects `33：PC720`. | The reply ID must equal the table ID. | G048 |
| `33：PC720` uses a fullwidth colon, so Set and Print throw. | The label uses an ASCII colon. Set sends `1F 1B 1F FF 21` and Print works. | G079, G080 |
| Invalid hex reaches the transport as null. | Invalid hex blocks the send and leaves the editor unchanged. | G027, G031 |
| Factory command test discards the QR job. | The factory panel sends QR like the maintenance panel. | G151 |
| Logo download can run with a stale prefix, a zero count or a partial gallery after a cancelled picker. The 255 limit is checked only when appending. | The gallery is rebuilt from the retained images each time. The count must be 1–255 and every image must fit 640 × 2304 before anything is sent. | G105, G107 |
| Logo previews accumulate on every rebuild. | Previews show exactly the retained images. | G105 |
| Print Logo has no range guard. | The logo number must be 1–255. | G110 |
| Writes have no upper bound: a full gallery (255 logos of 640 × 2304) is about 47 MB, over 14 hours at 9600 baud, and Erase logos (itself an `FS q`) can be cut halfway. | A write that could not finish in 30 minutes at the link's speed (over 1 611 000 bytes at 9600 baud and faster; a slower serial port allows less, 214 800 bytes at 1200 baud) is refused before anything is opened, with “Too large to send in one transfer”. Erase logos, like the download, is finished once its first byte is written. Bytes are unchanged. | G107, G108 |
| HEX parsing ignores checksums, record types, addresses and EOF, can dereference null without EOF, silently drops data records of 32 bytes or more and skips data records under 16 bytes, which truncates or shifts the image. Overlapping, reordered or sparse records are concatenated and flashed. | Records are checked for declared length and type, and EOF is required. Records of 32 bytes or more are rejected. Addresses count, including extended segment (02) and linear (04) records: the data must be one ascending, contiguous run. A data record under 16 bytes, a checksum mismatch, data that ends past the 32-bit address space, or overlapping, out-of-order or discontinuous data refuses the file with its line number. A file whose first data address is not 0x08004000 is refused with both addresses (see below). | G159 |
| Download can start on a failed, empty or stale parse, or after the device changed. | Flash is enabled only after a successful parse on the same HID device. The image is discarded after each attempt. | G161 |
| Only exact lowercase `.bin` selects binary. | The extension match is case-insensitive. A BIN file is still accepted, as in the original, but the flash confirmation names the file and its size and says that a .bin file cannot be validated. | G160 |
| Firmware polling starts only on a mouse click on the tab header. Repeated clicks stack timers. | Polling runs while the Firmware tab is visible, however it was selected. Reconnect restarts it. | G157, G158 |
| A serial number over 32 bytes can throw or split a multibyte character. | Whole trailing characters are dropped until the text fits 32 bytes. | G016, G155 |
| Set DIP and Write selected with no baud chosen send mask 00, silently selecting 38400. | Set DIP is disabled and Write selected leaves the software switches out until a baud is chosen or read. | G038, G103 |
| Read values, identity, status, counters and interface lights stay on screen after another printer is chosen, and Write selected sends the old printer's settings to the new one. | Choosing another printer (another USB attach, another USB printer behind Any printer, another IP or serial port) clears what was read, the identity, status, counters and that interface's light. The form values read from the previous printer are cleared too, so a row's own Set cannot send them. Write selected sends only fields read from the current printer or loaded from a `SettingPara.sp` profile, which stays a separate, explicit source and survives a change of printer; a field ticked after a partial read on another printer keeps the button disabled. The values and the printer are fixed when Write selected, a row's Set or Factory default is clicked and checked again when it gets its turn; if the printer changed it sends nothing and asks for a new read. Every confirmation names the destination printer and the value a row's Set writes, and is fixed when it opens: if the printer changes before the user confirms, nothing is sent. | G037, G038 |
| Bulk writes skip an empty row with a message and send the rest. | All selected rows are validated first. Nothing is sent if one is invalid. | G038, G156 |
| Factory default clears counters before it knows whether the settings are valid. | The settings are validated before the counters are cleared. | G156 |

## Firmware start address (safety deviation)

The original ignores HEX addresses: it concatenates the data records and always erases and writes from the GD32 application start, 0x08004000 (G161, G163). A contiguous image built for another address would therefore be flashed at the wrong place. The macOS app refuses a HEX file whose first data address is not 0x08004000, with a message that names the address found and the one expected. A `.bin` file carries no addresses and is still accepted, with the existing confirmation that says it cannot be validated. This is a deliberate safety deviation chosen without a genuine G80 image to compare against; revisit it when one is available, in case genuine images start elsewhere or carry records before the application. G159, G160

## Stricter reads

- The cut beeper accepts enable 0 or 1, not 0–10. A count or duration of 0 is shown, and written back as 1. Disconnect accepts 0–9, not 10. Other ranges match the spec. G066, G042
- Write selected is enabled only when every field it would send was read validly from the current printer or loaded from a profile. The original enabled it after any reply. Rejected fields are named in an alert. G037, G038
- Wi-Fi name and password must encode to 1–16 bytes. G142, G144
- Interval and continuous-cut counts reject non-digits. G032, G132

## Encoding

The original encodes the serial number, Wi-Fi fields and code page labels with the Windows ANSI code page, which depends on the machine. The macOS app uses the printer's encoding instead. Automatic follows the printer language exactly like the editor rule: Big5 when the language is BIG5, GB18030 otherwise. The Encoding picker can override it for every text the app sends. Characters the chosen encoding cannot represent stop the send instead of being replaced. Text files open as UTF-8 with UTF-16 and UTF-32 BOM detection, and invalid UTF-8 is reported instead of decoded with replacement characters. G016, G027, G030, G080, G142, G144

## Hidden features under Advanced

The original collapses these controls or has no binding for them. They are reachable from the Advanced tab.

| Group | IDs |
| --- | --- |
| Administrator login, password dialogs and idle lock | G022–G026 |
| Import and save `SettingPara.sp` | G019, G021 |
| Factory production: identity, tests and factory default | G145–G156 |
| SDRAM and flash tests | G138, G139 |
| Statistics and status refresh, alternate live status | G118, G167 |
| Clear error count, clear all counters | G126, G127 |
| Chip locked message | G164 |
| Black-mark settings, shown disabled because the vendor wrote no handlers | G111–G117 |

File size and flash address, hidden in the original, are shown on the Firmware tab once a file is parsed. G162, G163

## Not offered

| Original | Reason | IDs |
| --- | --- | --- |
| `SW_DATE` `1F 1B 10 05 00` | Defined but never sent, and no reply handler exists. | G168 |
| `HIDInterface.Send(string)` | Dormant overload. Typed UTF-16LE text in an ID 01 report puts the first character's low byte where the bootloader reads an opcode: 02 erase, 03 write, 04 leave. | G171 |

## Administrator

- Passwords are masked. The original shows the administrator password in plain text. G023
- After an idle logout the whole Parameter tab and Factory default are locked. The original locked a subset of parameter controls and left inclusion boxes, Set DIP and head-close cut enabled. The ten-minute timer keeps running while POS Printer Test is shown, and the login is checked again before G80 Utility's controls come back. G025
- Login never grants system privileges. The original manifest requests administrator rights. G022

## Platform substitutions

| Original | macOS |
| --- | --- |
| COM names from `SerialPort.GetPortNames`, last port selected automatically | `/dev/cu.*` devices. A port is never chosen implicitly. G003, G004 |
| USB printers from the registry and `\\?\` paths | IOKit printer-class interfaces, refreshed on IOKit arrival and removal. G002, G006, G007, G169 |
| HID bootloader through SetupDi and registry paths | IOHIDManager matching VID 28E9 and PID 028B. Exactly one device must be present. Report ID 01 is added once to output reports. Input reports are accepted under any report ID and their first byte dropped, like the original's `ReadCompleted`. G157, G161, G170 |
| Last IP in `HKLM\SOFTWARE\ZLPPT` | The `IP` user default. It is also saved whenever the field changes. G001, G172 |
| `SettingPara.sp` in the working directory | Chosen with a save or open panel, written atomically and read with a schema-locked NRBF reader. G019, G021 |
| English selector with dormant Chinese dictionaries | System language, English or Spanish, through string catalogs. G017, G018 |

## Interface changes

- G80 Utility is a tool in the Printer Utilities window, next to POS Printer Test. The window title shows the tool's name, G80 Utility. The original says “Clinet”.
- The connection bar is shared with POS Printer Test: USB, Serial and Network instead of RS232, USB and Ethernet. Its serial port, baud rate and flow control are stored in POS Printer Test's Printer.ini. G80 links use that baud and flow control with 8 data bits, no parity, one stop bit, DTR and RTS on, so the default RTS/CTS matches the original; the baud list is POS Printer Test's, a superset of the original's four rates. G003–G005
- The printer IP is restored from Printer.ini at launch. Every edit also saves it as G80's own IP preference, which closing the window saves as before. G001, G172
- A USB printer is selected automatically when it is plugged in, from its descriptors only; nothing is sent. Unplugging it stops the status monitor and timed send. G002
- Every action runs through a gate shared with POS Printer Test. It waits for a POS send in progress and is refused with a notice in the footer while POS AutoSend runs or the hex console is connected. The status monitor, timed send and firmware flash hold the gate for their whole run, so POS cannot write between ticks.
- Confirmation is required for interface test (feed and cut), restart, Set SN, every parameter setter, Set MAC, bulk write, Set DIP, factory default, logo download and erase, print logo, code page print, every test, continuous cutting, counter clears, Wi-Fi writes, Print, editor send and timed send, and firmware flash. Questions that write a MAC say that a new address will be generated.
- While an action or timer runs, other printer actions are disabled. The original allowed overlapping actions.
- From the moment the flash confirmation is accepted, including while the flash waits for POS Printer Test's work to finish, quitting or closing the window is refused with an alert, the tool switch stays on G80 Utility and the tab and menu shortcuts stay on Firmware. Cancel works until the first write to the bootloader. G161
- Software DIP controls follow the selected mode. The original changed them only after writing the mode. G095–G103
- The Wi-Fi password is masked until revealed. Password reads and writes are not written to the traffic log. G143, G144
- Interface test reports every failure in one alert. G010–G013
- NUL padding is removed from displayed serial numbers, model text and Wi-Fi fields. G015, G140–G143
- Additions: the hex console with a traffic log, the Encoding picker, a Cancel button for long actions, ⌘1–⌘6 tab shortcuts (G80 Utility menu) and the `-tool`, `-tab` and `-console` launch flags.
