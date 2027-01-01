# G80 Utility Client 1.7.2(r) · macOS implementation specification

Static interoperability analysis of Gainscha's WPF customer utility. The English window title says **G80 Utility Clinet v1.7.2(r)**. Assembly and file versions are 1.0.0.0, product `PirnterUtility`. The installed 459,264-byte program has SHA-256 `fbbb8987e03199e1fc0ba42acf2529552a0e5084078a75fbcec527186b8a3dc2`. The MSI embedded cabinet contains exactly two files. Both match the supplied EXE and 67,646-byte ICO byte for byte by SHA-256. The MSI File table agrees. Installer support streams include MSVBDPCADLL, VSDNETCFG, icons and bitmaps. There is no additional application DLL, language pack, driver or configuration file. The nested ZIP also contains bootstrap and .NET 4 installers. See inventory (`resources/inventory.txt`), project (`decompiled/G80Utility_Customer.csproj`), manifest (`decompiled/app.manifest`) and assembly metadata (`decompiled/Properties/AssemblyInfo.cs`).

The assembly has meaningful names and ordinary control flow, with no evident obfuscation. ILSpyCmd 11.3.0.10298 with .NET Framework 4.0 reference assemblies recovered C# and BAML as XAML. Full IL (`decompiled/assembly.il`) retains compiler-generated startup and event connectors elided from the project. Raw manifest streams, artwork, dictionaries and the WPF theme are under [resources](resources/). These files were inspected as data. No vendor code ran and no device was contacted. The MSI identifies Gainscha as manufacturer and 1.7.2 as product version. Audit results (`resources/audit.json`) identify the metadata, inputs and resource streams checked.

## How to read the specification

- [Connection lifecycle](#connection-lifecycle) · [Identity and status](#identity-and-status) · [Data transfer](#data-transfer) · [Parameters](#parameters) · [Maintenance and factory](#maintenance-and-factory) · [NV logos](#nv-logos) · [Firmware](#firmware) · [Persistence and hidden dialogs](#persistence-and-hidden-dialogs)
- [Control register](#control-register) · [Localized strings](#localized-strings) · [Exact fixed payloads](#exact-fixed-payloads) · [Offline verification examples](#offline-verification-examples) · [Limits of the evidence](#limits-of-the-evidence) · [Coverage](#coverage-and-reproduction) · [Function checklist](#function-checklist)
- Unqualified methods are in G80MainWindow.xaml.cs (`decompiled/G80Utility/G80MainWindow.xaml.cs`), abbreviated M. X means G80MainWindow.xaml (`decompiled/G80Utility/G80MainWindow.xaml`). C means Tool.Command (`decompiled/G80Utility.Tool/Command.cs`). [Machine-readable constants](resources/commands.json) retain source spacing and hyphens. Method and resource names preserve vendor spelling. Each `@Key` references the exact strings in the localization table. Labels in the parameter and checklist tables use English. Main XAML line references resolve the resource keys for the other languages. Messages are modal unless a field or status line is specified.
- Bytes are hexadecimal. Counts, indices and offsets are decimal, zero-based, with inclusive ranges unless stated. `P` expands to `1F 1B 1F`, `H` to `1F 1B 1F 53 5A 4A 42 5A 46`. Concatenation adds no separators or implicit bytes. All ordinary dispatched writes, test pages, logo operations and print data use `BeepOrSetting` → `NoReceive` without ACK, checksum, automatic suffix or retry. A successful send only indicates a host write attempt. Ordinary settings and test requests expect no application-level response. A blank display or a timeout does not prove that the device ignored a write. Read sizes include the entire response. `?×8` denotes eight bytes the reader skips, with any additional checks stated explicitly. Strings encoded with `Encoding.Default` use the Windows system ANSI code page (ACP), which depends on the machine.
- For Swift, isolate each physical connection in a serial actor, use Data and checked slices, loop for partial writes and exact-length reads, impose a finite cancellable deadline and update SwiftUI on the main actor. These are implementation recommendations. Preserve the packet formats below. Confirm side effects before tests, writes, erase, and flash. In particular **Interfaces Test feeds and cuts**, **Set MAC generates a new address**, and **Factory Default clears statistics and applies current form values**.

## Launch and accessibility

`G80Utility.App.Main/InitializeComponent` loads App.xaml (`resources/App.xaml`), theme and zh-TW application resources, then X. M constructor calls `setDefaultLanguage`, records OS major.minor, calls `UIInitial`, attaches `ContentRendered` and registers `Window_Closing` twice. Main window 1035×740, minimizable, dark background, horizontal top connection/identity/other groups, tab strip, bottom status. The initial page is Data Transfer. Tab order is Data Transfer, Parameter Setting, NV Logo, collapsed BLine Settings, Printer Statistics, collapsed factory production, Firmware Upgrade. Hidden features use static `Visibility="Collapsed"`. Login never changes visibility. No separate customer flag switch was found. The fourth Printer Statistics column contains two overlapping groups, with the visible Wi-Fi/Bluetooth panel in front of the collapsed advanced tests. The main window can be minimized and closed. No menu, tray UI, print preview of editor data, or other top-level application window was found.

`setDefaultLanguage/Language_SelectionChanged/LoadLanguage` select only entry 0, English. Main-window resources overlay en-US on application zh-TW. zh-CN exists without a selector entry. The entry points in full IL are G80Utility.App.InitializeComponent and Main (IL file lines 22434–22525). PirnterUtility.App is an empty second application class. The URI expression is `"Language\\" + name + ".xaml "` including a trailing space, and failed loads are swallowed. `BitmapTool.LoadLanguage` performs a similar merge on application resources when checking images, potentially replacing the zh-TW fallback. Missing dynamic keys may render blank or resolve through outer dictionaries, and missing `FindResource` keys may throw. A separate owned dialog does not automatically inherit the main window's local overlay. Literal labels stay in their original language.

`UIInitial` creates DeviceViewModel, selects 115200 and RS232, fills density 1–10 and the code-page list, clears DIP baud, loads last IP, refreshes DIP labels and disables WriteAll. Parameter inclusion boxes start checked. The only selected parameter combo is HeadCloseCutCom at 0. Software DIP controls start enabled even with no mode chosen. No printer query occurs merely on launch. The connection radios map to the exact DeviceType strings RS232, USB and Ethernet. The two picker bindings are RS232Device and USBDevice using DisplayName. Changing target does not automatically stop timers or disable other selectors. `WindowThd_ContentRendered` installs hot-plug notifications. `Window_Closing` saves the target IP and disposes the current firmware timer. Window activation/deactivation controls the hidden login inactivity clock.

## Connection lifecycle

### Target selection and discovery

`ConnectType_SelectionChanged` refreshes both lists and sets DeviceType from the exclusive radios USB, Ethernet or RS232. The three independent interface-test boxes, all initially checked, do not select the target. `UsbNotificationHandler` repeats the refresh on every WM_DEVICECHANGE (537, 0x219) without filtering wParam. USBDetector.RegisterUsbDeviceNotification (`decompiled/G80Utility.Tool/USBDetector.cs`) calls user32 RegisterDeviceNotification with type 5, class `A5DCBF10-6530-11D2-901F-00C04FB951ED` and window handle via HwndSource. This is a local device event. DeviceViewModel (`decompiled/G80Utility.ViewModels/DeviceViewModel.cs`) removes previous objects, inserts into both collections then filters by DeviceType. Device.DisplayName (`decompiled/G80Utility.Models/Device.cs`) shows a COM name or linked USB port. Serial restores its last selected index if known, otherwise last item. USB always chooses last item. Empty lists have index −1. Stale stored path/name fields are possible when selection disappears.

**Serial.** `getSerialPort` enumerates SerialPort.GetPortNames with pairwise duplicate removal, no VID/PID or sort. `RS232_SelectedChnaged` stores name and index. `BaudRateCom_SelectionChanged` maps indices 0–3 to 9600, 19200, 38400, 115200 bps, updates application property BaudRateSetting and closes the old port. RS232Connect.OpenSerialPort (`decompiled/G80Utility.Tool/RS232Connect.cs`) sets 8 data bits, no parity, one stop, RequestToSend hardware handshake, DTR and RTS enabled, read and write timeouts 500 ms each, opens and discards output then input buffers. Its return value is true on failure. `SerialPortSendCMD` writes the entire array once. On NeedReceive a task calls `ReceiveInfo` repeatedly reading the remaining count at the accumulated offset. Exceptions flag failure, potentially publishing a zero-filled tail. Serial settings are assigned before the try block, so reopening an already open monitor port can throw. Swift equivalent is an enumerated serial device and termios with matching line settings.

**USB printing.** `getUSBSNandDescription/getUSBConnectStatus/getUSBInfoandUpdateView/DeviceSelectUSB_SelectionChanged` use HKLM\SYSTEM\CurrentControlSet. Enumerate `Control\DeviceClasses\{28d78fad-5a12-11d1-ae5b-0000f803a8c2}` (USB printer interface), split DeviceInstance on backslash for VID/PID component [1] and serial [2], read `#\Device Parameters` Port Number (default 0 → USB000, decimal minimum 3 digits) and optional Port Description. On OS 5.1 use `#\Control\Linked` equal to "1". Otherwise match DeviceInstance against numbered values 0 through Count−1 in `Services\usbprint\Enum`. Missing class or XP control gives @USBNotRegistYet. Only linked entries appear. Re-find first subkey containing both components, lowercase, replace first four characters with `\\?\` and restore serial casing. There is no fixed printer VID/PID restriction. Uncalled `getUSBPortName` also looks under `Enum\USBPRINT\<model>\<instance>\Device Parameters\PortName` using space-to-underscore description matching.

USBConnect (`decompiled/G80Utility.Tool/USBConnect.cs`) uses Kernel32 (`decompiled/G80Utility.Tool/Kernel32.cs`) CreateFile access C0000000, share 3, OPEN_EXISTING 3, FILE_FLAG_OVERLAPPED 40000000. `USBSendCMD` calls WriteFile once and waits on ERROR_IO_PENDING 997 via GetOverlappedResult(true). `USBReceiveData` requests the full size each iteration into offset zero, accumulates the count, and stops after three attempts. Its counter adds 1000 per attempt without sleeping. The third pending read exits before waiting, earlier waits can block indefinitely. Short total marks failure. `closeHandle` sets USBHandle to −1 before calling CloseHandle, leaking the original handle. No raw endpoint, alternate setting or numeric interface number is specified. On macOS inspect the USB printer-class descriptors for bidirectional bulk pipes and confirm device ownership. The HID bootloader below is a separate interface.

**Ethernet.** `chekckEthernetIPText/checkIPFormat` require four decimal octets, first 1–255, remaining 0–255, no leading zeros, spaces or hostname. Empty target → @IPEmpty, invalid → @ErrorFormat, red indicator and stop timers. EthernetConnect.connectToPrinter/EthernetConnectStatus/EthernetSendCmd/EthernetReceive/disconnect (`decompiled/G80Utility.Tool/EthernetConnect.cs`) use IPv4 TCP **9100**, reconnect if IP changed or status ≠1. BeginConnect waits 100 ms for completion, sets code 1 on signal without EndConnect, 2 on timeout/disconnect, 0 on exception. The callback signals a ManualResetEvent. Send waits up to 2000 ms for that signal and state 1, shows green, starts a background receiver before a NeedReceive write, then calls Socket.Send once. Receive uses a single blocking Socket.Receive into an expected-size zeroed array, ignores returned count and publishes the array. No receive deadline is set. Disconnect aborts an active receiver, closes socket and resets status. No UDP, broadcast, network scan, subnet-mask setting, remote IP assignment over discovery, Bluetooth transport, driver queue or spooler API occurs. Wi-Fi and Bluetooth settings use the selected connection. A dormant "wifi" DisplayName branch and WIFIPort field do not implement a transport.

### Probes, dispatch and failure behavior

`ConnectTest_Click` checks each selected box in order, independent of the radio. It closes/reopens serial first, tests USB only with an invalid handle and tests Ethernet after target validation. Each asks for 8 bytes and compares BitConverter's hyphenated string with Contains.

| Interface | Request | Required reply |
|---|---|---|
| Serial | 1F 1B 10 01 00 | 1F 1B 1F 48 46 10 01 00 |
| USB | 1F 1B 10 02 00 | 1F 1B 1F 48 46 10 02 00 |
| Ethernet | 1F 1B 10 03 00 | 1F 1B 1F 48 46 10 03 00 |

After the checks `send3empty` always attempts the radio target, even if no box is checked. Reopen, write `0A 0A 0A` then `1D 56 42 00` separately and close. Serial sleeps 1000 ms after close. This final step requires no positive probe.

Most button handlers call `DifferInterfaceConnectChkAndSend` once per action. A newly opened serial or USB connection first sends `1F 1B 10 04 00`, expects 9 bytes containing `1F 1B 1F 48 46 10 04 00` and one extra status byte. `check*Communitcation/is*CommunicateOK` set a separate M connection flag and green light or clear flag, red and @FailToSend. USB PrintLogo, CodePagePrint and both continuous cuts skip this probe and set the flag true even if opening failed. Already-open transports reuse their flags. `AllFunctionCollection` runs only with the flag true and usually closes after the complete action including batches. `SendCmd(byte[],string,int)` routes through SerialPortConnect, USBConnectAndSendCmd or EthernetConnectAndSendCmd. These recheck M's flag, Ethernet also rechecks IP. There is no automatic retry or normal inter-command delay.

Ethernet has an important gating bug. Its success probe case exists but the caller skips it on success. A successful explicit Interfaces Test can prime the flag for later actions. The monitor and timed-send paths bypass this gate. A green TCP indicator signals a send attempt and can precede a valid response.

In the dispatch path the caller reads `EthernetConnect.EthernetConnectStatus()` and calls `checkEthernetCommunitcation` only when the result is not 1, so the success branch that would set M's flag never runs from here. It then runs `AllFunctionCollection(cmdType)` and disconnects only if `isEthernetConnected` is already true.

Reads spin on `while (!...isReceiveData)` and only parse a non-null `mRecevieData` inside that loop. Serial and USB publish the buffer then set the flag true, so a race can skip parsing. Ethernet success publishes the buffer without setting the flag and the loop breaks on the buffer. Do not rely on this race for synchronization. `connectFailUI` uses red icon, modal error and SysStatusText in #FFEF7171. Missing COM → @NotSettingComport, open failure → @CannotOpenComport, USB missing/open failure → @NotSettingUSBport, Ethernet state 0 → @NotSettingEthernetport, 2 → @ConnectTimeout. `SendCmdFail` after probes and selected direct operations stops timers, clears the respective M flag and reports @ConnectTimeout on class-level failure. No generic per-write success dialog. `Restart_Click/AllFunctionCollection` sends `H 11 00 00`, resets low-level serial/USB IsConnect and TCP status and makes all lights grey. M's separate flags are not explicitly reset there.

**Failure details.** Success changes the circle only. SysStatusText can retain an older error. A missing COM name or USB path yields just a dialog in the probe and direct paths. In ordinary dispatch and timer paths this also stops both timers. Open errors go through connectFailUI. Explicit testing closes COM after a probe, USB only inside the buffer-processing branch or failure cleanup, TCP after testing. A failed dispatch probe can leave an open handle. Ordinary per-command senders do not call SendCmdFail. Its checks use the class flags, and USB only sets IsConnect on a read. A fresh write-only USB timer or feed test can consequently report a timeout after transmitting. M's flags start false and are distinct from these class flags. Starting a monitor directly does not itself set M's flag. On a fresh session this can suppress the second, detailed query because the direct query already left the handle open.

M.SerialPortConnect and RS232Connect.ReceiveInfo show why an apparently successful read may leave the form unchanged.

The consumer loops while `RS232Connect.isReceiveData` is false and, inside that loop, calls `setParaColumn` and stops as soon as `mRecevieData` is non-null. The producer stores the received buffer in `mRecevieData` and only then sets `isReceiveData` to true. When both happen between two checks of the loop condition, the loop ends without parsing.

## Identity and status

- `RoadPrinterSN/SetPrinterInfo` send `H 12 01 01`, read 70 bytes. Ignore 0–7. Map each byte directly to a Unicode character, including zeros. These positions are inferred from the UI placeholders and the three fixed loops in SetPrinterInfo. SN 8–39 goes to PrinterSNTxt and PrinterSNFacTxt. For 40–49 remove one leading underscore and all spaces, append 50–59 unchanged, then fullwidth `：` and 60–69 unchanged. Show this model/version/date string in both module labels. The initial literal model labels are placeholders. C.SW_DATE `1F 1B 10 05 00` has no call site or decoder.
- `SetSNBtn_Click/editSNAuthority/SetPrinterSN/snWriteInPrinter` use main PrinterSNTxt even for the factory button (its "factory" marker is never consulted). Empty string silently skips the SN payload after the connection gate. Send `H 12 01 02` then 32 ACP bytes, zero-pad or truncate to 32 (44 total), clear main text after sending. The oversized branch also calls `sn_reg.Remove(32, sn_reg.Length - 32)` and can fail if multibyte encoding exceeds 32 bytes in fewer characters. No SN password check or 16-character enforcement.
- `StatusMonitorBtn_Click/startStatusMonitorTimer/timer_Elapsed/PrinterNowStatus/showPrinteNowStatus` toggle on caption containing Start, 启动 or 開啟. Set destination "bottom", use @StopStatusMonitor, invoke on dispatcher every 1000 ms. Every tick calls OpenSerialPort or ConnectUSBDevice unconditionally on the respective target, or reuses an available TCP connection. Send `1F 1B 10 04 00` → 9 bytes, status at offset 8. No header validation in this reader. It does not close after each poll. Stop disposes timer, restores @StartStatusMonitor and clears StatusMonitorLabel on manual stop. Error stops do not explicitly clear that label. Stopping the monitor itself does not close a transport. Both interval and status timers use Dispatcher.BeginInvoke and can queue ticks while the UI is blocked. Neither prevents the other from starting.
- `PrinterStatusQueryBtn_Click` changes shared destination to "maintain", runs the same live read, then independently dispatches `queryPrinterStatus`, `1F 1B 42 01 01` → 13 bytes. `setPrinterStatus` skips 0–7, displays status at 8 in PrinterStatusText, unsigned big-endian [9–10]/1000 as voltage in V and unsigned big-endian [11–12] as temperature with @degree. Both use ordinary culture-dependent ToString. The live timer will continue writing the maintenance field until restarted. The second action is subject to the ordinary gate and may be skipped. If the first action closed the handle, a fresh probe may occur.
- `setPrinterStatustoUI` interprets bits 0–5 **active low** in order @HeadOpen, @PaperOut, @CutterError, @DrawerOpen, @TPHOverheadted, @ErrorOccured. Append `；` after each active message. If low six are all set, show @Ready alone. Ignore bits 6 and 7. Example `3F` → Ready, `3C` → Head Open；Paper Out；.
- `MaintainTab_MouseLeftButtonDown` would read statistics then, if connected, live and detailed status. X line 584 and the IL connector have no such subscription. Opening this tab alone does not implement that auto-refresh. `ReadNowStatus` switch arms also exist without callers.

## Data transfer

`CmdContentTxt` accepts returns and wraps. Its initial @DefaultText is actual printable text. `getTransferData` restores it on empty send even in hex mode. `convertEncoding` selects Big5 only when printer LanguageSetCom index is 1, GB18030 otherwise including −1, Korean and Japanese. This is independent of display language and CodePageCom. `SendCmdBtn_Click/SendCmd()` sends the encoded text exactly (Windows multiline text normally uses CR LF), no automatic feed. `SendEnterBtn_Click` labeled Print sends only `0A`. `ClearCmdBtn_Click` blanks the editor. `OepnFileBtn_Click` opens one *.txt with @SelectFolder and @AllFiles, sets the path briefly then replaces it with File.ReadAllText (UTF-8 default with BOM detection), leaving hex mode unchanged.

`HexModeCheckbox_Checked` replaces the text with contiguous uppercase X2 hex of encoded bytes. Unchecking decodes via `StringToByteArray` and the current encoding. Only ASCII spaces are removed. No command terminator or input line normalization is added by the converter. Convert pairs base 16. Odd length, tabs, line breaks or invalid hex give @HexStringError and null. Invalid uncheck leaves the original text, invalid send may propagate null to transport. No length field or hex prefix is added.

`NumberValidationTextBox` applies only to interval PreviewTextInput, rejects `[^0-9]+` with IME off. Pasting and overflow are not guarded. `SendCmdItervalBtn_Click` parses int even on stop, blank → 0. Start caption contains Start, 开始 or 開始. `startSendCmdTimer/timer_Send` dispatch every interval in milliseconds (initial 500), changing to @StopSendCmd. Nonpositive values can throw. Each tick `SendCmdWithInterval` recomputes current bytes, opens/reuses target without probe and writes once. RS232 and USB request no response. TCP requests 9 bytes but never consumes them in the UI. `stopSendCmdTimer` stops/disposes, restores @StartSendCmd and closes the current radio transport if a timer exists.

## Parameters

`IsParaSettingChecked` snapshots the 27 inclusion boxes to Config (`decompiled/G80Utility.Tool/Config.cs`). Individual buttons ignore the boxes. `SelectAllorClearAll` sets or clears boxes in CommunicatePanel, PropertyColumn1/2 plus cut beep, code page, DIP switch and head-close cut, leaving DIP value bits unchanged. `ReadAllBtn_Click/readALL` and `WriteAllBtn_Click/sendALL` run in the order below, each selected row once in a shared dispatch. The DIP-value row uses only current DIPSwitchCom index 0, independent of its inclusion box, immediately after optional DIP mode. Clear All can therefore still send a DIP value. A combo index of −1 in a single-picker setter shows @ColumnEmpty and returns from that setter, so other selected rows can still run. Set DIP, Set MAC and the three cut-beep buttons have the separate behavior below.

**Read** each row with `H <key> 01`. Key is two literal hex bytes, including those resembling decimal values. For example, reading speed sends `1F 1B 1F 53 5A 4A 42 5A 46 31 31 01`. A matching 10-byte reply ending `00 FA` selects 250 mm/s. Each row starts after the preceding receive loop exits. Length is total bytes requested. `setParaColumn` looks for the two key bytes anywhere in the hyphenated reply, using independent Contains checks. There is no universal eight-byte prefix test. Multiple matches are possible. Values begin at 8 or are taken from the end. `checkIsGetData` maps the last byte to a zero-based picker index unless specified. Decimal ranges below describe accepted raw numbers. Out-of-range leaves previous choice and sets system status to the field's display resource immediately followed by @NotReadParameterYet in red. Any return through the end of setParaColumn enables WriteAll, including unrecognized replies. A loaded file alone does not. The form also displays the static @WarningText above the operations. **Write** alternatives use combo order starting at zero, slash separates mutually exclusive suffixes. There is no per-row read button. Each method below is in M, using C constants.

| Setter | Include when checked | Control and ordered options | Key | Length | Read into UI | Write (hex) |
| --- | --- | --- | --- | --- | --- | --- |
| SetIP (M2555) | SetIPCheckbox | SetIPText | 30 10 | 12 | IPv4 [8–11] | P 91 00 49 50 + IPv4 |
| SetGateway (M2580) | SetGatewayCheckbox | SetGatewayText | 30 11 | 12 | IPv4 [8–11] | H 30 11 02 + IPv4 |
| SetMAC (M2606) | SetMACCheckbox | SetMACText | 30 12 | 14 | hex [8–13] | P 91 00 49 44 00 47 50 r1 r2 r3 |
| AutoDisconnect (M2612) | AutoDisconnectheckbox | AutoDisconnectCom → N/A · 1Mins · 2Mins · 3Mins · 4Mins · 5Mins · 6Mins · 7Mins · 8Mins · 9Mins | 30 13 | 9 | index 0–10 (10 has no item) | P 95 01 02 03 11 12 13 (55 00 / 33 01 / 33 02 / 33 03 / 33 04 / 33 05 / 33 06 / 33 07 / 33 08 / 33 09) |
| ConnectClient (M2658) | ConnectClientbox | ConnectClientCom → 1Client · 2Cleints | 30 14 | 9 | 1–2 minus 1 | P 99 01 02 03 11 12 13 (55 / 33) |
| EthernetSpeed (M2679) | EthernetSpeedCheckbox | EthernetSpeedCom → 10Base · 10Base/100Base | 30 15 | 9 | index 0–1 | P 9D 11 12 13 01 02 03 (33 / 55) |
| DHCPMode (M2700) | DHCPModeCheckbox | DHCPModeCom → Static · Mode 1 · Mode 2 · Mode 3 | 30 16 | 9 | index 0–3 | P 10 13 14 15 19 18 17 (11 / 22 / 33 / 44) |
| USBMode (M2728) | USBModeCheckbox | USBModeCom → VCOM · UTP | 30 17 | 9 | index 0–1 | P A3 16 17 18 19 18 17 (67 / 76) |
| USBFixed (M2749) | USBFixedCheckbox | USBFixedCom → Unfixed · Fixed | 30 18 | 9 | index 0–1 | P 9C 11 12 13 01 02 03 (55 / 33) |
| CodePageSet (M2770) | CodePageSetCheckbox | CodePageCom | 31 36 | 9 | last byte = ID, see below | P FF id |
| LanguageSet (M2786) | LanguageSetCheckbox | LanguageSetCom → GB18030 · BIG5 · Korean · Japanese · Japanese SHIFT JIS · Japanese JI | 31 28 | 9 | 1–6 minus 1 | P EE 11 12 13 55 0A / P EE 11 12 13 33 0A / P EE 11 12 13 66 0A / P EE 11 12 13 44 0A / P 9E 11 12 13 01 02 03 55 / P 9E 11 12 13 01 02 03 33 |
| FontBSetting (M2820) | FontBSettingCheckbox | FontBSettingCom → Unsupport · Support | 31 23 | 9 | index 0–1 | P E5 09 06 03 (77 / AA) |
| CustomziedFont (M2841) | CustomziedFontCheckbox | CustomziedFontCom → Not Enabled · Enabled | 31 29 | 9 | index 0–1 | H 31 29 02 (00 / 01) |
| SetDirection (M2862) | DirectionCheckbox | DirectionCombox → 80250N · H80250 | 31 13 | 9 | index 0–1 | P 92 10 11 12 15 16 17 (33 / 55) |
| MotorAccControl (M2883) | MotorAccControlCheckbox | MotorAccControlCom → Off · On | 31 14 | 9 | index 0–1 | H 31 14 02 (00 / 01) |
| AccMotor (M2904) | AccMotorCheckbox | AccMotorCom → 1.0 · 0.8 · 0.6 · 0.4 · 0.2 | 31 15 | 9 | 10,8,6,4,2 → index 0…4 | P 16 19 16 18 15 17 14 (01 / 02 / 03 / 04 / 05) |
| PrintSpeed (M2935) | PrintSpeedCheckbox | PrintSpeedCom → 200mm/s · 250mm/s · 300mm/s | 31 31 | 10 | BE16 [8–9] 200,250,300 → 0,1,2 | P 96 01 02 03 11 12 13 (66 / 55 / 33) |
| Density (M2960) | DensityCheckbox | DensityCom → 1 · 2 · 3 · 4 · 5 · 6 · 7 · 8 · 9 · 10 | 31 27 | 9 | 1–10 minus 1 | P A9 06 05 04 03 02 01 (16 / 61 / 01 / 02 / 03 / 04 / 05 / 06 / 07 / 08) |
| PaperOutReprint (M3006) | PaperOutReprintCheckbox | PaperOutReprintCom → Off · On | 31 21 | 9 | index 0–1 | P F4 11 22 33 (33 / 55) |
| PaperWidth (M3027) | PaperWidthCheckbox | PaperWidthCom → 58MM · 80MM | 31 30 | 9 | index 0–1 | P A4 01 02 03 11 12 13 (33 / 55) |
| HeadCloseCut (M3048) | HeadCloseCutCheckbox | HeadCloseCutCom → Not Cut · Cut | 31 17 | 9 | index 0–1 | H 31 17 02 (00 / 01) |
| YOffset (M3069) | YOffsetCheckbox | YOffsetCom → 1.0 · 0.5 | 31 18 | 9 | index 0–1 | H 31 18 02 (00 / 01) |
| MACShow (M3090) | MACShowCheckbox | MACShowCom → Decimal · Hexadecimal | 31 24 | 9 | index 0–1 | P A5 04 05 06 09 08 07 (23 / 22) |
| QRCode (M3111) | QRCodeCheckbox | QRCodeCom → Off · On | 31 25 | 9 | index 0–1 | P 94 01 02 03 11 12 13 (55 / 33) |
| LogoPrintControl (M3132) | LogoPrintControlCheckbox | LogoPrintControlCom → Not Print Logo · Print Logo | 31 20 | 9 | index 0–1 | H 31 20 02 (00 / 01) |
| DIPSwitch (M3153) | DIPSwitchCheckbox | DIPSwitchCom → Software DIP · Hardware DIP | 31 34 | 9 | index 0–1 | P C0 15 14 13 12 11 10 (77 / AA) |
| DIPSetting (M3176) | DIPSwitchCom = 0 | DIP controls | 31 35 | 9 | bitfield below | P A1 10 11 12 13 14 15 bits |
| CutBeepSettings (M3259) | CutBeepSettingCheck | 3 combos | 31 32 | 11 | [8–10] enable, count, duration | H 31 32 02 [enable] duration count |

Expanded write vectors (`resources/option-writes.json`) give complete packets for the 22 simple fixed-choice setters. The read value can differ from the byte written. In particular Density settings 1 and 2 end in literal hex 16 and 61. The code uses the last **two** bytes for PrintSpeed, the last **one** for acceleration and DIP value, and offsets 8 onward for IP, gateway, MAC and the cut beeper. MAC displays uppercase hex joined by colons. Prefixes for the read-error message are the corresponding button resource keys at X162–500, except that the DIP value has no validation error and the three beeper values use their own buttons' keys. The app makes independent substring tests, so a parameter value containing a different key can accidentally update a second field or cause an out-of-range access. In Swift, associate a reply with the requested field, check the complete expected length and record unexpected matches.

IP and gateway replies follow the same pattern. The reply is formatted with `BitConverter.ToString` (uppercase hex pairs joined by hyphens) and tested with independent substring checks against `Command.RE_IP_CLASSFY` and `Command.RE_GATEWAY_CLASSFY`. Each match calls `checkIsGetData` for its text box (`SetIPText`, `SetGatewayText`) with the SetIP or SetGateway resource as the error prefix, without subtract-one and with offset 0.

`SetIP/SetGateway` validate like target IP, with empty → @ColumnEmpty, malformed → @ErrorFormat. Emit the four octets in written order, e.g. 192.168.1.2 → C0 A8 01 02. Do not adjust the connection target. `collectMacAddress` generates three independent Random.Next(0,255) values (0–254), prepends `00 47 50` and displays six uppercase colon-separated octets. Even a bulk write after a read or file load generates a fresh MAC. The text field does not supply the bytes.

### Software DIP and cut beeper

`DIPSwitch` enables DIPGroupBox on writing software index 0, disables on hardware index 1. Changing selection or reading the mode alone does not do this. `DIPSettingBtn_Click` silently ignores indices other than 0. `DIPSetting` creates one byte with LSB first bit numbering, writes it, then shows @BaudChangeWarning. `setParaColumn` reverses the six low bits on read. `CheckBoxChanged/DipContentChk` update the adjacent red labels on either toggle and startup.

|Bit|CheckBox stem|Unchecked, wire 1|Checked, wire 0|
|---|---|---|---|
|0|Cutter|@Enable|@Disable|
|1|Beep|@Disable|@Enable|
|2|Density|@Normal|@Dark|
|3|ChineseForbidden|@No|@YES|
|4|CharNumber|@48|@42|
|5|Cashbox|@OpenNotCut|@OpenAndCut|

DIPBaudRateCom indices 0,1,2,3 mean 19200,9600,115200,38400 respectively and contribute masks C0,80,40,00. Unselected also contributes 00. Invert this lookup on read. All unchecked plus 115200 yields `7F`. Do not synchronize communication baud automatically.

`CutBeepSettings` is shared by three buttons. Only all three unset produces @ColumnEmpty. Output after `H 31 32 02` is enable index 00 or 01 (omitted if unset), duration index+1 then count index+1, with unselected numeric fields yielding 00. Duration units are unspecified. The read path treats [9] as **count** and [10] as **duration**, reversing the apparent write order. It accepts [8] from 0 to 10 even though there are two options. Both other fields accept 1–10. Example On, duration 3, count 7 writes `01 03 07`.

On write, `CutBeepSettings` appends the duration byte `CutBeepDurationgCom.SelectedIndex + 1` and then the count byte `CutBeepTimesCom.SelectedIndex + 1`. On read, `setParaColumn` passes reply byte [9] to `checkIsGetData` for `CutBeepTimesCom` (BeepTimes prefix) and byte [10] for `CutBeepDurationgCom` (BeepDurationg prefix), both with subtract-one and an upper bound of 10.

### Character tables

CodePage.getCodePageList (`decompiled/G80Utility.Tool/CodePage.cs`) is the complete list. `CodePageSet` parses decimal text before ASCII colon and sends one byte. `setParaColumn` matches the first `codePageList[i].Split(':')[0].Contains(num.ToString())` using last reply byte in decimal. Unknown IDs can therefore match substrings, otherwise report @SetCodePage + @NotReadParameterYet. The fullwidth colon in `33：PC720` causes int.Parse to fail on set and print. Its intended ID is clear from the label. No downloadable glyph table or custom font file loader occurs. Font B and customized font are switches.

`AllFunctionCollection("CodePagePrint")` rejects unselected with @ColumnEmpty. One write concatenates `1B 40 1C 2E 1B 33 6B 1B 74`, low byte of parsed decimal ID, `1D 21 11`, complete ACP label, CODEPAGE_PRINT_CHAR1, same label again, CODEPAGE_PRINT_CHAR2. Those arrays contain hexadecimal test grids 80–FF and formatting commands, including a final cut and reset. Total 376 + twice the label byte count (9 + 1 + 3 + 185 + 178 fixed bytes). For index 0 the label is the seven ASCII bytes 30 3A 50 43 34 33 37, giving a 390-byte job. Exact hex is in the fixed payload appendix.

Two valid reply IDs select an earlier entry. Hex 37 (decimal 55) matches the digits in 255:Thai at index 30. Hex 48 (decimal 72) matches the unseparated 33：PC720 at index 27. A later Set or Print can therefore change the code page or throw. This table gives the result of evaluating the actual predicate. To reproduce it for arbitrary byte values use the first matching item, including full label text where the ASCII separator is absent.

The predicate walks `codePageList` in order. For each item it takes the text before the first ASCII colon (the whole label when there is none) and selects the item if that text contains the decimal digits of the reply ID. The first such item wins.

| Index | Literal label | ID byte | Windows index on read |
| --- | --- | --- | --- |
| 0 | 0:PC437 | 00 | 0 |
| 1 | 1:Katakana | 01 | 1 |
| 2 | 2:PC850 | 02 | 2 |
| 3 | 3:PC860 | 03 | 3 |
| 4 | 4:PC863 | 04 | 4 |
| 5 | 5:PC865 | 05 | 5 |
| 6 | 6:West Europe | 06 | 6 |
| 7 | 7:Greek | 07 | 7 |
| 8 | 8:Hebrew | 08 | 8 |
| 9 | 9:East Europe | 09 | 9 |
| 10 | 10:lran | 0A | 10 |
| 11 | 16:WPC1252 | 10 | 11 |
| 12 | 17:PC866 | 11 | 12 |
| 13 | 18:PC852 | 12 | 13 |
| 14 | 19:PC853 | 13 | 14 |
| 15 | 20:lranll | 14 | 15 |
| 16 | 21:Latvian | 15 | 16 |
| 17 | 22:Arabic | 16 | 17 |
| 18 | 23:WPC1251 | 17 | 18 |
| 19 | 24:PC747 | 18 | 19 |
| 20 | 25:WPC1257 | 19 | 20 |
| 21 | 27:Vietnam | 1B | 21 |
| 22 | 28:PC864 | 1C | 22 |
| 23 | 29:PC1001 | 1D | 23 |
| 24 | 30:Uigur | 1E | 24 |
| 25 | 31:Hebrew | 1F | 25 |
| 26 | 32:WPC1255 | 20 | 26 |
| 27 | 33：PC720 | 21 (parse fails) | 27 |
| 28 | 34:WPC1256 | 22 | 28 |
| 29 | 35:WPC1257(N | 23 | 29 |
| 30 | 255:Thai | FF | 30 |
| 31 | 48:WPC1254(T | 30 | 31 |
| 32 | 50:PC437 | 32 | 32 |
| 33 | 51:Katakana | 33 | 33 |
| 34 | 52:PC437 | 34 | 34 |
| 35 | 53:PC858 | 35 | 35 |
| 36 | 54:PC852 | 36 | 36 |
| 37 | 55:PC860 | 37 | 30 |
| 38 | 56:PC881 | 38 | 38 |
| 39 | 57:PC863 | 39 | 39 |
| 40 | 58:PC865 | 3A | 40 |
| 41 | 59:PC866 | 3B | 41 |
| 42 | 60:PC855 | 3C | 42 |
| 43 | 61:PC857 | 3D | 43 |
| 44 | 62:PC862 | 3E | 44 |
| 45 | 63:PC864 | 3F | 45 |
| 46 | 64:PC737 | 40 | 46 |
| 47 | 65:PC851 | 41 | 47 |
| 48 | 66:PC869 | 42 | 48 |
| 49 | 67:PC928 | 43 | 49 |
| 50 | 68:PC772 | 44 | 50 |
| 51 | 69:PC774 | 45 | 51 |
| 52 | 70:PC874 | 46 | 52 |
| 53 | 71:WPC1252 | 47 | 53 |
| 54 | 72:WPC1250 | 48 | 27 |
| 55 | 73:WPC1251 | 49 | 55 |
| 56 | 74:PC3840 | 4A | 56 |
| 57 | 75:PC3841 | 4B | 57 |
| 58 | 76:PC3843 | 4C | 58 |
| 59 | 77:PC3844 | 4D | 59 |
| 60 | 78:PC3845 | 4E | 60 |
| 61 | 79:PC3846 | 4F | 61 |
| 62 | 80:PC3847 | 50 | 62 |
| 63 | 81:PC3848 | 51 | 63 |
| 64 | 82:PC1001 | 52 | 64 |
| 65 | 83:PC2001 | 53 | 65 |
| 66 | 84:PC3001 | 54 | 66 |
| 67 | 85:PC3002 | 55 | 67 |
| 68 | 86:PC3011 | 56 | 68 |
| 69 | 87:PC3012 | 57 | 69 |
| 70 | 88:PC3021 | 58 | 70 |
| 71 | 89:PC3041 | 59 | 71 |

## Maintenance and factory

`PrinterInfoRead/setPrinterInfotoUI` send `1F 1B 41 31 01` and read **30** bytes, skipping 0–7 and 24–29. Convert each field from concatenated big-endian hex via Convert.ToInt32(hex,16), so 4-byte values with high bit set display as signed. Show decimal text in disabled fields. `SelectAllBtn_Click` checks the five boxes. `CLeanPrinterInfoBtn_Click` tests `IsPrinterInfoAllChecked` before taking a fresh snapshot. It requires a sixth error flag never assigned true. Normally `AllFunctionCollection("CleanPrinterInfoOneByOne")` calls `IsPrinterInfoChecked` and writes the checked rows in order, then the handler dispatches another statistics read even with no boxes checked.

|Field|Reply offsets|Clear request|
|---|---|---|
|FeedLinesTxt|8–11|H 41 11 02|
|PrintedLinesTxt|12–15|H 41 12 02|
|CutPaperTimesTxt|16–19|H 41 13 02|
|HeadOpenTimesTxt|20–21|H 41 14 02|
|PaperOutTimesTxt|22–23|H 41 15 02|
|Error (no control or decoder)|unknown|H 41 16 02|
|All via cleanPrinterInfo|—|H 41 30 02|

`PrinterStatusQueryBtn_Click` is described under identity. For `AllFunctionCollection` test cases, both test panels share the following actions. The advanced memory group and entire factory panel are collapsed.

|Case or method|Transmission and behavior|
|---|---|
|PrintTestShort / PrintTestLong|H 43 11 00 / H 43 16 00, printer-generated self-tests|
|PrintEvenTest|PRINT_EVEN_TEST, 650 literal bytes, 13 rows of 48 characters (start/end markers, hashes, numbers and capitals) followed by CR LF per row|
|BeepTest / OpenCashBox|H 43 13 00 / H 43 14 00|
|CutTimesMaintain / CutTimesFactory|Parse respective textbox as signed Int32. Empty or invalid → @ErrorFormat. Repeat 1D 56 42 00 once per count, none for ≤0. Ethernet sleeps 100 ms after each including last. No cap.|
|CMDTestMaintain|IsMaintainTestChecked snapshots QR, general, page boxes. Write selected CMD_TEST_QRCODE, CMD_TEST_GENERAL, CMD_TEST_PAGEMODE arrays separately in that order. No selection means no test payload.|
|CMDTestFactory|IsFactortyChecked snapshots equivalent boxes. QR branch only executes `_ = Command.CMD_TEST_QRCODE;`. General and page arrays still send in order.|
|SDRAMTest / FlashTest|H 44 10 00 / H 44 11 00, no host result parser. X682–683 say one beep for success, three for failure|

`FactoryDefaultBtn_Click` is a sequence of three separately gated actions. It dispatches `cleanPrinterInfo` (all counters), snapshots parameter boxes, dispatches `sendALL` using current settings, then `PrintTestLong`. It does not load factory values. No separate reset-to-defaults packet exists here.

In order, the handler calls `DifferInterfaceConnectChkAndSend` with `cleanPrinterInfo`, then `IsParaSettingChecked`, then `DifferInterfaceConnectChkAndSend` with `sendALL` and finally with `PrintTestLong`.

**Black mark.** The collapsed BLine tab has four blank mm fields and six buttons for length, width, feed, feed-and-cut and two tests. They have no event bindings, validators or C commands. @LoadBLineSettings is a resource only.

### Bluetooth and Wi-Fi

`LoadBTName/LoadWIFIName/LoadWIFIPwd` use `H 30 19 01`, `H 30 20 01`, `H 30 21 01` respectively. Read 24 bytes, ignore 0–7, cast 8–23 individually to characters in `setBTNametoUI/setWIFINametoUI/setWIFIPwdtoUI`. No encoding decoder or header check. BT's `text.Replace("\0", "");` discards its result. All three may retain embedded NULs. The password is visible plain text. BT name has no write handler. `SetWIFIName/SetWIFIPWD` reject empty with @ColumnEmpty, then remove NULs. `ConvertStringToHex(string)` encodes ACP, rejects over 16 bytes with @WIFINameTooLarge or @WIFIPwdTooLarge and right-pads with 00 to 16 bytes. Send `H 30 20 02` or `H 30 21 02` followed by those 16 bytes. Exactly 16 gets no trailing zero. No SSID discovery, authentication mode, pairing or BT PIN commands. C.RE_BT_NAME, RE_WIFI_NAME and RE_WIFI_PWD hold unused match strings 30-19, 30-20 and 30-21. The corresponding readers never test them.

## NV logos

Source M `OpenImgFileBtn_Click/CleanGalleryBtn_Click/nvLogoRadioBtnChecked/AllFunctionCollection` and BitmapTool (`decompiled/G80Utility.Tool/BitmapTool.cs`).

1. Multi-select filters in order *.bmp, *.jpg, *.gif, *.png, *.tif. Default BMP, restore directory. Exact filter text is `Bitmap Image|*.bmp|JPeg Image|*.jpg|Gif Image|*.gif|Png Image|*.png|TIFF Image|*.tif`. Clear compiled buffer and seed `1C 71` **before** displaying picker. On acceptance append file paths in order. Only the append-to-existing branch checks total >255 → @ExceedMaxNumber, without rolling back. First selection is unchecked. `checkBitmapRange` validates each unscaled pixel height ≤2304, then width ≤640, then area ≤2,048,000, else @ExceedMaxHeight, @ExceedMaxWidth or @ExceedMaxSize. The English message says 2034, code says `if (bmpHeight > 2304)`. Area is redundant given dimensions. Largest accepted full-size image uses 184,320 pixel bytes plus four dimension bytes. Decode failures have no dedicated UI error handler. Invalid-path removal filters out all equal entries while incrementing the loop index, potentially skipping the next item. No aggregate memory check.
2. Rebuild bytes for all retained images and display their count. WPF BitmapImage → BmpBitmapEncoder → GDI+ Bitmap. `ToGray(bitmap,1)` locks 24bpp BGR, accounts for row stride and replaces all components by truncated (B+G+R)/3. Unused mode 0 uses 0.114B+0.587G+0.299R. `isBlackWhite` skips threshold if every gray is 0 or 255. Otherwise `Thresholding` uses this exact integer iteration. There is no dithering, resampling or aspect correction on wire.

```text
hist = 256 counts of grayscale intensity
lo, hi = minimum and maximum observed gray
old = -1
next = floor((lo + hi) / 2)
repeat at most 100 times while old != next
    old = next
    A = intensities lo <= g < old
    B = intensities old < g < hi
    mean(S, fallback) = fallback if sum(g*hist[g]) == 0
                        else floor(sum(g*hist[g]) / sum(hist[g]))
    next = floor((mean(A,20) + mean(B,180)) / 2)
pixel = white if gray > old else black
```

3. `getBmpHighandLowHex` writes unsigned little-endian ceil(width/8), then unsigned little-endian ceil(height/8). `bitmapToHexString/BitmapHexStringZeroStuffing` emit **column-major** data. For each x from left to right, for each vertical 8-row block top to bottom, start at 0, shift left and OR 1 for black, 0 for white, for each existing row in the block. Black is detected by `GetPixel(...).Name.Contains("000000")` after conversion. First pixel is bit 7 of a full block. Partial bottom groups are **right-aligned**, since the loop skips nonexistent rows before `Convert.ToInt16(text, 2)`. Append zero bytes for whole missing rightmost columns up to rounded width. Data size = 8 × ceil(width/8) × ceil(height/8). Example one 1×3 image black/white/black → `1C 71 01 01 00 01 00 05 00 00 00 00 00 00 00`.
4. Download builds one write `1C 71 n [xL xH yL yH pixels]×n`, no gaps or final terminator, then @WaitforRedLight. Count is first parsed byte of fileNameArray.Length formatted X2 minimum. Empty compiled buffer → @GalleryEmpty. When all imported paths fail validation, the prefix can still be present and the count zero. Cancel after opening has already reset buffer to the prefix, so a stale count or null list is possible. Validate count 1…255 and a complete buffer before reproducing this operation. Clear Logo in printer sends exactly `1C 71 01 01 00 01 00 00 00 00 00 00 00 00 01`, defining a single nearly blank 8×8 pattern. Local gallery is unaffected.
5. Canvas previews use original image for already binary images, thresholded PNG otherwise. Stretch.Fill 100×100 square, 100×200 portrait, 200×100 landscape. Left 20, top 30 + sum of prior heights + 55 per prior image, ordinal text 15 below image, height 25, @Ordinal + 1-based number + @piece. Rebuilding appends previews without clearing old children. Clear All Images removes previews, buffer and file list and blanks count without sending.
6. Print Logo uses `1C 70 n m` where n is Int32 decimal from NVLogoPieceTXT, default 1, formatted hex X2 and parsed as bytes. Invalid text → @PrintPieceEmpty. No range guard, so values outside 0–255 can make an invalid hex length or extra bytes. m is 00 single, 01 double width, 02 double height or 03 both. This operation is one of the USB probe exemptions.

## Firmware

### Device and UI lifecycle

M `FWUpdateTab_MouseLeftButtonDown` binds to the header label's mouse event, not generic tab selection. It clears both progress bars, status, hidden size/address and elapsed fields (`UIintial`), closes any old IAP object, constructs IAP_download (`decompiled/G80Utility.HID/IAP_download.cs`), calls Initial, connects callbacks and starts a 1000 ms timer. `ReconnectBtn_Click` does the same but disposes the previous timer, reattaching the UI status delegate only when neither file-success flag is set. Repeated header clicks may accumulate handlers/timers. Keyboard tab selection can skip this setup. `openfileAndDownloadUIControl` gates both Open File and Download on nonempty device status different from @DeviceDisconnected. `device_connect_status_ui` sets @DeviceConnected and disables reconnect on connect. On removal it shows @DeviceDisconnected, enables reconnect, disables open/download and unusually marks the current file-type success flag true. An initial false→false state may leave the text blank. The callbacks are registered after asynchronous polling starts, so a very early status change can be missed. UIintial leaves the file path and device text intact. All three buttons lack an initial XAML disable flag, so missing initialization can leave Open and Download callable with a null IAP object. Manual edits to path/status/time fields have no dedicated handlers.

`IAP_download.Initial/StatusConnected` and HIDInterface.AutoConnect/ReadWriteThread_DoWork/Connect (`decompiled/G80Utility.HID/HIDInterface.cs`) poll every 500 ms while disconnected. Stop on a real connected→disconnected transition. Dispose sleeps 200 ms during disconnect. Hid.getHIDRegistryPath/OpenDevice (`decompiled/G80Utility.HID/Hid.cs`) scans HKLM\SYSTEM\CurrentControlSet\Control\DeviceClasses\{4d1e55b2-f16f-11cf-88cb-001111000030}, lowercase paths containing 28e9 and 028b, same `\\?\` construction. CreateFile read/write, no sharing, overlapped, existing. Confirm HidD_GetAttributes VID **28E9** (10473), PID **028B** (651) and HidD_GetSerialNumberString contains empty string (any serial). First match wins. The alternate `GetHidDeviceList` via HidD_GetHidGuid and SetupDi enumeration flags 18, indices 0–63, is unused. No ordinary printer command enters bootloader mode in this code.

HidD_GetPreparsedData → HidP_GetCaps supplies actual input/output report byte lengths, then HidD_FreePreparsedData. Asynchronous FileStream BeginRead repeats, `ReadCompleted` strips the first byte (report ID), passes the remaining input buffer without validating ID or actual count through HidDataReceived → DataReceived → read_data, storing latest bytes and setting a shared ManualResetEvent. Exceptions trigger removal. `HIDInterface.Send(byte[])` builds a length-prefixed temporary array but calls `oSp.Write(new report(1, byData))` with original data. `Hid.Write` writes a zero-filled output report, byte 0 = **01** report ID, then min(payload length, output length − 1) payload bytes. A full data packet needs 64 bytes including report ID. The original stream uses a SafeFileHandle with ownsHandle false and CloseDevice closes only the stream. The unused Send(string) overload encodes UTF-16LE and then uses the same byte path. IOHIDManager should match both IDs and inspect descriptor lengths. Account for report ID handling in the macOS API exactly once.

Two easily confused details are visible in HIDInterface.Send and IAP_download.erasure_section. Only byData is transmitted. The 10-byte PE initializer at RVA 0x6033C contains 02 08 00 40 00 00 00 00 00 00. IL at erasure_section offsets 0013–004B overwrites address and length before the send. The live bytes for address 0x08004000 are 00 40 00 08.

`HIDInterface.Send` builds a temporary array holding the payload length in byte 0 followed by the payload, but writes `new report(1, byData)`, so only the original payload goes out, after report ID 01; a failed write returns false. `erasure_section` fills a 10-byte array whose first element is command 02, followed by the start address as four bytes, least significant first, then the reserved byte and the length, as in the transaction table below.

### Files and progress

`OpenFWfileBtn_Click` clears success/type flags, opens one *.hex or *.bin, @SelectFolder / @AllFiles. Only exact lowercase ".bin" selects binary. Cancel displays @Status + @FailedOpen in FilePathTxt and disables Download. Success sets path, calls `updata_file_button_Click`, enables Download immediately. Binary `get_bin_array` reads the entire file via FileStream/BinaryReader, Int32 length, no header or checks, synchronously. Null path or read failure returns silently and can leave the timer in step 1. FileStream(path, FileMode.Open) uses read/write access. There is no explicit close in this routine. A successful BIN load skips the HEX progress and parse messages. HEX `hex_file_to_bin_array` runs on a background thread with two StreamReaders. Null path → @SelectFileFirst, open error → @FileError. Status @Parsing. It expects Intel HEX-like lines, but actually implements this subset.

It reads lines until one starts with `:00000001`. For every line that starts with `:` followed by `1`, it appends the characters from zero-based index 9 up to, but not including, the last two. After each line it reads the next one and adds that line's length minus 11 to a progress counter, then updates progress.

Concatenate data characters starting at zero-based 9 excluding the final two checksum characters only for records beginning `:1` (count high nibble 1). Stop at prefix `:00000001`. Ignore addresses, record type, declared length, checksums, gap filling and extended address records. Short final data records beginning `:0` are skipped. Convert successive hex pairs to bytes, allocating floor(ACP byte count of hex text / 2). Missing EOF after a data line can dereference null. No file signature, board model or flash bounds check. First pass progress denominator = line count+1, numerator starts 2 then increments per processed line. Show integer percent, 100, then conversion index×100/byte count and 100, @ParseCompleted. Parse exception clears status, shows @CanNotParse, but falls through to `convert_bin_done = true`. Both formats cache the path and image globally. An already true success flag skips re-reading that format, and download_code(object) copies the global buffer after the option reply when the matching format flag is true. Both use the same flash layout, using fixed address 134234112 = 0x08004000. Do not enable an actual flash operation on a failed, empty or stale parse.

`DownloadFWBtn_Click` resets byte counters, may call file processing again if a success flag or isBin is true, then starts `IAP_download.download_code(object)` without awaiting HEX. The actual gate is `if (!convert_bin_done && !G80MainWindow.isLoadHexSuccess)` → @ParseFirst, step 3. `timer_1s_Tick` increments byte seconds in step 1 (convert) or 2 (download), step 3 blanks download time and resets that counter, 0 idle. `updata_ui_status_text` codes 1/4 parse status/percent, 5/6 write status/percent, 7 modal, 9 "sending" disables all three action buttons, "finish" enables all three. Codes 2/3 set **size then address** labels respectively and 8 opens IAPDialog, but none of 2,3,8 has a caller in this image.

### HID transaction

The following payloads **exclude** report ID 01 and trailing zero-fill. Reset the shared event before steps 1 and 2 and each data write. Step 4 has no reset or wait. A Write return value is ignored. Only responses specified below are checked. No packet number, CRC, inter-block sleep, retransmission, memory readback or verification phase exists.

|Step and method|Payload|Wait and result|
|---|---|---|
|1 · read_opt_byte|01|Show @ReadChipOption and "sending". Sleep 2000 ms, wait up to another 3000 ms. Any received report suffices. No option bits inspected. Timeout → @FailedReadChipOption, "finish", step 3.|
|2 · erasure_section|02 00 40 00 08 00 L0 L1 L2 L3|Address little-endian, reserved 00, unpadded byte length UInt32 little-endian. Sleep 500 ms then wait up to 10000 ms. First payload byte must equal 01. Otherwise @EraseMemoryError, step 3 without "finish".|
|3 · download_code(byte[], window)|03 + 62 data bytes|Show @SendingData. Send continuous chunks, advancing by 62 even on short tail. After final write only, wait up to 1000 ms for first payload byte 02. Failure → @BurningFailed, "finish", step 3.|
|4 · GD32HIDIAP_LeaveIAP|04|No wait. Show @UpgradeCompleted and modal @CloseHead, step 0. Buttons depend on disconnect/reconnect. No automatic ordinary restart packet.|

The 63-byte payload array is allocated once before the loop. The final partial chunk retains prior contents beyond its copied prefix. If the first chunk is short, the remainder is zero. The UI computes floor(advanced × 100 / original length) using Int32 arithmetic, possibly above 100 before WPF clamps it. For a 63-byte image with byte values 00…3E, the second payload is `03 3E 01 02 … 3D`.

Each iteration copies the next part of the image into the payload array starting at index 1 (for the last chunk only the remaining length − offset bytes), advances the offset by 62 and sends the whole array.

## Persistence and hidden dialogs

`LoadLastIP/SaveLastIP/createSNRegistry/getRegistry/setRegistry` create HKLM\SOFTWARE\ZLPPT if missing and initialize string Path to `C:\` on creation. The Path value has no later use. Read IP string, default empty, into EhternetIPTxt. On closing store current text as IP even if invalid. The manifest requests administrator privileges. Properties.Settings (`decompiled/G80Utility.Properties/Settings.cs`) exposes no user settings. No automatic language, baud, serial choice, Wi-Fi credentials, login or gallery persistence is implemented. The three discovery registry areas described under connections and HID are read-only device state. For macOS a user preference suffices for IP.

**Hidden parameter files.** `WriteParaSettingFIleBtn_Click` validates before creating/overwriting relative `SettingPara.sp` in current working directory, FileShare.None. `CheckTextBoxEmpty/CheckComboBoxEmpty` check every direct textbox and combo in child rows of CommunicatePanel (including disabled MAC) and combo text in PropertyColumn1/2, plus CodePageCom and DIPSwitchCom indices ≠−1. No inclusion filter. Head-close, cut-beep and DIP baud outside those loops can be unset. Failure → @ColumnEmpty. `LoadParaSettingFIleBtn_Click` reads the same file with FileShare.Read. Empty → @GNSettingEmpty, missing → @NotFoundSettingFile, other exceptions not handled. Neither operation transmits. Format is .NET BinaryFormatter NRBF, G80Utility.Models.ParaSettings (`decompiled/G80Utility.Models/ParaSettings.cs`), assembly G80Utility_Customer 1.0.0.0. For compatibility use a restricted data-only reader for this exact field schema. Native storage may use Codable. No sample profile was supplied.

Fields in declaration order from `saveParatoFile/readParafromFile` follow. Int32 fields store indexes including −1. Boolean fields store logical **inverse** on both save and restore. No batch inclusion boxes are saved.

| Field | Type | UI source and destination |
| --- | --- | --- |
| IpAddress | string | SetIPText.Text |
| Gateway | string | SetGatewayText.Text |
| MacAddress | string | SetMACText.Text |
| AutoDisconnectIndex | int | AutoDisconnectCom.SelectedIndex |
| ConnectClientIndex | int | ConnectClientCom.SelectedIndex |
| EthernetSpeedIndex | int | EthernetSpeedCom.SelectedIndex |
| DHCPModeIndex | int | DHCPModeCom.SelectedIndex |
| USBModeIndex | int | USBModeCom.SelectedIndex |
| USBFixedIndex | int | USBFixedCom.SelectedIndex |
| CodePageSetIndex | int | CodePageCom.SelectedIndex |
| LanguageSetIndex | int | LanguageSetCom.SelectedIndex |
| FontBSettingtIndex | int | FontBSettingCom.SelectedIndex |
| CustomziedFontIndex | int | CustomziedFontCom.SelectedIndex |
| SetDirectionIndex | int | DirectionCombox.SelectedIndex |
| MotorAccControlIndex | int | MotorAccControlCom.SelectedIndex |
| AccMotorIndex | int | AccMotorCom.SelectedIndex |
| PrintSpeedIndex | int | PrintSpeedCom.SelectedIndex |
| DensityIndex | int | DensityCom.SelectedIndex |
| PaperOutReprintIndex | int | PaperOutReprintCom.SelectedIndex |
| PaperWidthIndex | int | PaperWidthCom.SelectedIndex |
| HeadCloseCutIndex | int | HeadCloseCutCom.SelectedIndex |
| YOffsetIndex | int | YOffsetCom.SelectedIndex |
| MACShowIndex | int | MACShowCom.SelectedIndex |
| QRCodeIndex | int | QRCodeCom.SelectedIndex |
| LogoPrintControlIndex | int | LogoPrintControlCom.SelectedIndex |
| DIPSwitchIndex | int | DIPSwitchCom.SelectedIndex |
| CutterCheck | bool | CutterCheckBox.IsChecked (inverted) |
| BeepCheck | bool | BeepCheckBox.IsChecked (inverted) |
| DensityCheck | bool | DensityCheckBox.IsChecked (inverted) |
| ChineseForbiddenCheck | bool | ChineseForbiddenCheckBox.IsChecked (inverted) |
| CharNumberCheck | bool | CharNumberCheckBox.IsChecked (inverted) |
| CashboxCheck | bool | CashboxCheckBox.IsChecked (inverted) |
| DIPBaudRateComIndex | int | DIPBaudRateCom.SelectedIndex |
| CutBeepEnable | int | EnableCutBeepCom.SelectedIndex |
| CutBeepTimes | int | CutBeepTimesCom.SelectedIndex |
| CutBeepDuration | int | CutBeepDurationgCom.SelectedIndex |

**Hidden administrator.** `AdminLoginBtn_Click` ignores clicks while logged in. Dialog (`resources/Dialog.xaml`) is a 250×250 centered owner modal with error icon, @PwdTitle, @EnterAdminPwd, focused unmasked PwdTextBox. Dialog.OKButton_Click/CancelButton_Click (`decompiled/G80Utility/Dialog.xaml.cs`) return true (default) or false. Cancel does nothing. Equality against Config.ADMIN_PWD, initialized empty, starts the idle timer, marks login and shows @LoginSuccess. Otherwise @PwdError. The unused EDIT_SN_PWD is also empty. `IdleAndLogoutTimerStart/idle_timer_tick` check every 10 seconds. More than 10 minutes deactivated or system idle via IdleCheck.GetLastInputTime (`decompiled/G80Utility.Tool/IdleCheck.cs`) (GetLastInputInfo, TickCount difference, zero on failure) stops the timer, clears login, shows @Logout and disables the affected controls.

`isParaSettingBtnEnabled` sets enabled state on import/save, the three cut-beep buttons and pickers, both code page buttons and picker, DIP mode button and picker, all bulk buttons, direct buttons/text/combos in communication and both property columns, and buttons/checkboxes/combos inside **nested** DIP stack panels. This can enable disabled MAC and WriteAll. The mode group itself remains governed by DIPSwitch. Inclusion boxes, direct DIP baud and Set DIP, and separate head-close row fall outside those loops. This routine is only called by login/logout. IAPDialog (`resources/IAPDialog.xaml`), 250×150 with error icon and @ChipIsLocked, is a dormant nonmodal owned window centered on screen via `widowInitial` using the current dictionary. No custom actions.

## Control register

Generated from all three forms. Lines refer to each form's XAML. Controls are in document order, with enclosing tab/group headings. Named layout elements are included for code references. Pure unnamed layout and styling are in the XAML. Each option list uses zero-based order, `@` gives its source dictionary key. Literal strings are identical in all languages. Empty textbox or label defaults to blank, toggles to false, combobox to no selection, progress to 0 of 100, visibility and enabled to true unless specified. Runtime overrides take precedence. A disabled field is display-only. Textboxes without a handler or explicit limit remain editable unless disabled. The XAML gives no maximum input lengths. Three unselected, noneditable combos at X226, X287 and X323 carry a literal Text property of “IP Address” even though no such item exists. This property does not select any value. The export tests that rely on Text may therefore differ from index validation. Placement and neighboring labels identify unnamed and unlabeled controls. Dynamic gallery elements are described above. Chinese-only literals include English glosses followed by the original text. Control JSON (`resources/controls.json`) preserves dimensions, exact attributes and bindings. The theme (`resources/themes/styles.xaml`) and inline X122–155 and X237–270 button styles describe presentation. The main (`resources/G80MainWindow.xaml`), login (`resources/Dialog.xaml`) and chip message (`resources/IAPDialog.xaml`) files determine layout.

| Line | Location | Type and identifier | Caption or initial content | State and options | Bound methods |
| --- | --- | --- | --- | --- | --- |
| 2 | Top | Window  | G80 Utility Clinet v1.7.2(r) (@WindowTitle) | — | — |
| 6 | Top | GroupBox  | Communication interface (@ConnectionInterface) | — | — |
| 10 | Communication interface | RadioButton RS232Radio | RS232 (@RS232) | GroupName=connection · runtime checked at launch | Checked → ConnectType_SelectionChanged |
| 11 | Communication interface | Image RS232ConnectImage | Images/grey_circle.png | — | — |
| 13 | Communication interface | ComboBox DeviceSelectRS232 | — | dynamic list of COM names from GetPortNames · runtime last available | SelectionChanged → RS232_SelectedChnaged |
| 14 | Communication interface | ComboBox BaudRateCom | — | options 0 9600, 1 19200, 2 38400, 3 115200 · runtime 3 (115200) | SelectionChanged → BaudRateCom_SelectionChanged |
| 23 | Communication interface | RadioButton USBRadio | USB (@USB) | GroupName=connection | Checked → ConnectType_SelectionChanged |
| 24 | Communication interface | Image USBConnectImage | Images/grey_circle.png | — | — |
| 26 | Communication interface | ComboBox DeviceSelectUSB | — | dynamic list of Linked USBnnn · runtime last linked | SelectionChanged → DeviceSelectUSB_SelectionChanged |
| 30 | Communication interface | RadioButton EhernetRadio | Ethernet (@Ethernet) | GroupName=connection | Checked → ConnectType_SelectionChanged |
| 31 | Communication interface | Image EthernetConnectImage | Images/grey_circle.png | — | — |
| 33 | Communication interface | TextBox EhternetIPTxt | — | runtime stored IP or blank | — |
| 36 | Communication interface | CheckBox rs232Checkbox | RS232 (@RS232) | IsChecked=True | — |
| 37 | Communication interface | CheckBox USBCheckbox | USB Printing Device (@USBPrintingDevice) | IsChecked=True | — |
| 38 | Communication interface | CheckBox EthernetCheckbox | Ethernet (@Ethernet) | IsChecked=True | — |
| 39 | Communication interface | Button ConnectTest | Interfaces Test (@InterfacesTest) | — | Click → ConnectTest_Click |
| 43 | Top | GroupBox  | Printer Information | — | — |
| 45 | Printer Information | Label  | Printer Serial Number： | — | — |
| 46 | Printer Information | TextBox PrinterSNTxt | — | — | — |
| 47 | Printer Information | Viewbox  | — | — | — |
| 48 | Printer Information | Label PrinterModule | ZLPPT01  VER1.01.00：2020-03-25 | — | — |
| 51 | Printer Information | Button ReadSNBtn | Load Info. | — | Click → ReadSNBtn_Click |
| 52 | Printer Information | Button SetSNBtn | Set SN | — | Click → SetSNBtn_Click |
| 56 | Top | GroupBox  | Others (@Others) | — | — |
| 59 | Others | Label  | Language： (@SelectLanguage) | — | — |
| 60 | Others | ComboBox language | — | options 0 English (@enUS) · runtime 0 | SelectionChanged → Language_SelectionChanged |
| 65 | Others | Button LoadParaSettingFIleBtn | Import parameters · 导入参数 | Collapsed | Click → LoadParaSettingFIleBtn_Click |
| 66 | Others | Button Restart | Restart Printer (@RestartPrinter) | — | Click → Restart_Click |
| 69 | Others | Button WriteParaSettingFIleBtn | Save parameters · 保存参数 | Collapsed | Click → WriteParaSettingFIleBtn_Click |
| 70 | Others | Button AdminLoginBtn | Administrator login · 登录管理员 | Collapsed | Click → AdminLoginBtn_Click |
| 76 | Tabs | TabControl  | — | TabStripPlacement=Top | — |
| 77 | Tabs | TabItem  | Data Transfer (@DataTransfer) | — | — |
| 78 | Data Transfer | Border DataSendTab | — | — | — |
| 80 | Data Transfer | GroupBox  | Send Data (@SendData) | — | — |
| 81 | Data Transfer / Send Data | TextBox CmdContentTxt | Enter the data needs to be printed, and click (@DefaultText) | AcceptsReturn=True · TextWrapping=Wrap · VerticalScrollBarVisibility=Auto | — |
| 86 | Data Transfer | Button SendCmdBtn | Send (@Send) | — | Click → SendCmdBtn_Click |
| 87 | Data Transfer | Button SendEnterBtn | Print (@Print) | — | Click → SendEnterBtn_Click |
| 88 | Data Transfer | Button ClearCmdBtn | Empty (@Empty) | — | Click → ClearCmdBtn_Click |
| 89 | Data Transfer | Button OepnFileBtn | Open File (@OpenFile) | — | Click → OepnFileBtn_Click |
| 92 | Data Transfer | CheckBox HexModeCheckbox | Hex Mode (@HexMode) | — | Checked → HexModeCheckbox_Checked, Unchecked → HexModeCheckbox_Unchecked |
| 95 | Data Transfer | Label  | Timed Sending Interval: (@TimedSendingInterval) | — | — |
| 96 | Data Transfer | TextBox SendCmdItervalTxt | 500 | IME disabled | PreviewTextInput → NumberValidationTextBox |
| 97 | Data Transfer | Label  | ms | — | — |
| 98 | Data Transfer | Button SendCmdItervalBtn | Start Timer (@StartSendCmd) | — | Click → SendCmdItervalBtn_Click |
| 105 | Tabs | TabItem  | Parameter Setting (@PrinterConfig) | — | — |
| 107 | Parameter Setting | Label ParaSettingTab | Parameter Setting (@PrinterConfig) | — | — |
| 109 | Parameter Setting | Border ParaSetTab | — | — | — |
| 112 | Parameter Setting | TextBlock  | Only download checked parameters to printer. (@WarningText) | — | — |
| 113 | Parameter Setting | GroupBox  | Operations For All Parameters (@OperationsForAll) | — | — |
| 114 | Parameter Setting / Operations For All Parameters | StackPanel AllSetAndRead | — | — | — |
| 115 | Parameter Setting / Operations For All Parameters | Button SelectBtn | Select All (@SelectAll) | — | Click → SelectBtn_Click |
| 116 | Parameter Setting / Operations For All Parameters | Button ClearAllBtn | Clear All (@ClearAll) | — | Click → ClearAllBtn_Click |
| 117 | Parameter Setting / Operations For All Parameters | Button ReadAllBtn | Load (@Load) | — | Click → ReadAllBtn_Click |
| 118 | Parameter Setting / Operations For All Parameters | Button WriteAllBtn | Set (@Set) | runtime disabled until setParaColumn or hidden login | Click → WriteAllBtn_Click |
| 121 | Parameter Setting | GroupBox  | Communication Parameter Setting (@CommunicationParameterSetting) | — | — |
| 159 | Parameter Setting / Communication Parameter Setting | StackPanel CommunicatePanel | — | — | — |
| 161 | Parameter Setting / Communication Parameter Setting | TextBox SetIPText | — | — | — |
| 162 | Parameter Setting / Communication Parameter Setting | Button SetIPBtn | Set IP (@SetIP) | — | Click → SetIPBtn_Click |
| 163 | Parameter Setting / Communication Parameter Setting | CheckBox SetIPCheckbox | — | IsChecked=True | — |
| 166 | Parameter Setting / Communication Parameter Setting | TextBox SetGatewayText | — | — | — |
| 167 | Parameter Setting / Communication Parameter Setting | Button SetGatewayBtn | Set Gateway (@SetGateway) | — | Click → SetGatewayBtn_Click |
| 168 | Parameter Setting / Communication Parameter Setting | CheckBox SetGatewayCheckbox | — | IsChecked=True | — |
| 171 | Parameter Setting / Communication Parameter Setting | TextBox SetMACText | — | disabled | — |
| 172 | Parameter Setting / Communication Parameter Setting | Button SetMACBtn | Set Mac Addr. (@SetMacAddress) | — | Click → SetMACBtn_Click |
| 173 | Parameter Setting / Communication Parameter Setting | CheckBox SetMACCheckbox | — | IsChecked=True | — |
| 176 | Parameter Setting / Communication Parameter Setting | ComboBox AutoDisconnectCom | — | SelectedIndex=-1 · options 0 N/A (@na), 1 1Mins, 2 2Mins, 3 3Mins, 4 4Mins, 5 5Mins, 6 6Mins, 7 7Mins, 8 8Mins, 9 9Mins | — |
| 188 | Parameter Setting / Communication Parameter Setting | Button AutoDisconnectBtn | Disconnect time (@AutomaticDisconnectTime) | — | Click → AutoDisconnectBtn_Click |
| 189 | Parameter Setting / Communication Parameter Setting | CheckBox AutoDisconnectheckbox | — | IsChecked=True | — |
| 192 | Parameter Setting / Communication Parameter Setting | ComboBox ConnectClientCom | — | SelectedIndex=-1 · options 0 1Client, 1 2Cleints | — |
| 196 | Parameter Setting / Communication Parameter Setting | Button ConnectClientBtn | Connections (@NumberConnections) | — | Click → ConnectClientBtn_Click |
| 197 | Parameter Setting / Communication Parameter Setting | CheckBox ConnectClientbox | — | IsChecked=True | — |
| 200 | Parameter Setting / Communication Parameter Setting | ComboBox EthernetSpeedCom | — | SelectedIndex=-1 · options 0 10Base, 1 10Base/100Base | — |
| 204 | Parameter Setting / Communication Parameter Setting | Button EthernetSpeedBtn | Net Speed (@CommunicationSpeed) | — | Click → EthernetSpeedBtn_Click |
| 205 | Parameter Setting / Communication Parameter Setting | CheckBox EthernetSpeedCheckbox | — | IsChecked=True | — |
| 208 | Parameter Setting / Communication Parameter Setting | ComboBox DHCPModeCom | — | SelectedIndex=-1 · options 0 Static (@Static), 1 Mode 1, 2 Mode 2, 3 Mode 3 | — |
| 214 | Parameter Setting / Communication Parameter Setting | Button DHCPModeBtn | DHCP (@DHCP) | — | Click → DHCPModeBtn_Click |
| 215 | Parameter Setting / Communication Parameter Setting | CheckBox DHCPModeCheckbox | — | IsChecked=True | — |
| 218 | Parameter Setting / Communication Parameter Setting | ComboBox USBModeCom | — | SelectedIndex=-1 · options 0 VCOM, 1 UTP | — |
| 222 | Parameter Setting / Communication Parameter Setting | Button USBModeBtn | USB Mode (@USBMode) | — | Click → USBModeBtn_Click |
| 223 | Parameter Setting / Communication Parameter Setting | CheckBox USBModeCheckbox | — | IsChecked=True | — |
| 226 | Parameter Setting / Communication Parameter Setting | ComboBox USBFixedCom | IP Address | SelectedIndex=-1 · options 0 Unfixed (@Unfixed), 1 Fixed (@Fixed) | — |
| 230 | Parameter Setting / Communication Parameter Setting | Button USBFixedBtn | USB Port (@USBPort) | — | Click → USBFixedBtn_Click |
| 231 | Parameter Setting / Communication Parameter Setting | CheckBox USBFixedCheckbox | — | IsChecked=True | — |
| 236 | Parameter Setting | GroupBox  | Printer Property Settings (@PrinterPropertySettings) | — | — |
| 285 | Parameter Setting / Printer Property Settings | GroupBox  | Set Cut to Beep (@SetCutBeepTitle) | — | — |
| 287 | Parameter Setting / Printer Property Settings / Set Cut to Beep | ComboBox EnableCutBeepCom | IP Address | SelectedIndex=-1 · options 0 Off (@Off), 1 On (@On) | — |
| 291 | Parameter Setting / Printer Property Settings / Set Cut to Beep | Button EnableCutBeepBtn | Enable Beep (@BeepEnable) | — | Click → EnableCutBeepBtn_Click |
| 292 | Parameter Setting / Printer Property Settings / Set Cut to Beep | ComboBox CutBeepDurationgCom | — | SelectedIndex=-1 · options 0 1, 1 2, 2 3, 3 4, 4 5, 5 6, 6 7, 7 8, 8 9, 9 10 | — |
| 304 | Parameter Setting / Printer Property Settings / Set Cut to Beep | Button CutBeepDurationgBtn | Duration (@BeepDurationg) | — | Click → CutBeepDurationgBtn_Click |
| 305 | Parameter Setting / Printer Property Settings / Set Cut to Beep | ComboBox CutBeepTimesCom | — | SelectedIndex=-1 · options 0 1, 1 2, 2 3, 3 4, 4 5, 5 6, 6 7, 7 8, 8 9, 9 10 | — |
| 317 | Parameter Setting / Printer Property Settings / Set Cut to Beep | Button CutBeepTimesBtn | Beep Times (@BeepTimes) | — | Click → CutBeepTimesBtn_Click |
| 318 | Parameter Setting / Printer Property Settings / Set Cut to Beep | CheckBox CutBeepSettingCheck | — | IsChecked=True | — |
| 321 | Parameter Setting / Printer Property Settings | GroupBox  | Code Page (@CodePage) | — | — |
| 323 | Parameter Setting / Printer Property Settings / Code Page | ComboBox CodePageCom | IP Address | SelectedIndex=-1 · see 72-entry character table | — |
| 324 | Parameter Setting / Printer Property Settings / Code Page | Button CodePageSetBtn | SetCodePage (@SetCodePage) | — | Click → CodePageSetBtn_Click |
| 325 | Parameter Setting / Printer Property Settings / Code Page | Button CodePagePrintBtn | Print Code Page (@PrintCodePage) | — | Click → CodePagePrintBtn_Click |
| 326 | Parameter Setting / Printer Property Settings / Code Page | CheckBox CodePageSetCheckbox | — | IsChecked=True | — |
| 329 | Parameter Setting / Printer Property Settings | StackPanel PropertyColumn1 | — | — | — |
| 331 | Parameter Setting / Printer Property Settings | ComboBox LanguageSetCom | — | SelectedIndex=-1 · options 0 GB18030 (@CNGB18030), 1 BIG5 (@TWBIG), 2 Korean (@Korean), 3 Japanese (@Japanese), 4 Japanese SHIFT JIS (@JapaneseSHIFTJIS), 5 Japanese JI (@JapaneseJI) | — |
| 339 | Parameter Setting / Printer Property Settings | Button LanguageSetBtn | Set Language (@SetLanguage) | — | Click → LanguageSetBtn_Click |
| 340 | Parameter Setting / Printer Property Settings | CheckBox LanguageSetCheckbox | — | IsChecked=True | — |
| 343 | Parameter Setting / Printer Property Settings | ComboBox FontBSettingCom | — | SelectedIndex=-1 · options 0 Unsupport (@Unsupport), 1 Support (@Support) | — |
| 347 | Parameter Setting / Printer Property Settings | Button FontBSettingBtn | FontB (@FontB) | — | Click → FontBSettingBtn_Click |
| 348 | Parameter Setting / Printer Property Settings | CheckBox FontBSettingCheckbox | — | IsChecked=True | — |
| 351 | Parameter Setting / Printer Property Settings | ComboBox CustomziedFontCom | — | SelectedIndex=-1 · options 0 Not Enabled (@NotEnabled), 1 Enabled (@Enabled) | — |
| 355 | Parameter Setting / Printer Property Settings | Button CustomziedFontBtn | Customize Font (@CustomizeTheFont) | — | Click → CustomziedFontBtn_Click |
| 356 | Parameter Setting / Printer Property Settings | CheckBox CustomziedFontCheckbox | — | IsChecked=True | — |
| 359 | Parameter Setting / Printer Property Settings | ComboBox DirectionCombox | — | SelectedIndex=-1 · options 0 80250N, 1 H80250 | — |
| 363 | Parameter Setting / Printer Property Settings | Button Direction | Feed Direction (@FeedingDirection) | — | Click → Direction_Click |
| 364 | Parameter Setting / Printer Property Settings | CheckBox DirectionCheckbox | — | IsChecked=True | — |
| 367 | Parameter Setting / Printer Property Settings | ComboBox MotorAccControlCom | — | SelectedIndex=-1 · options 0 Off (@Off), 1 On (@On) | — |
| 371 | Parameter Setting / Printer Property Settings | Button MotorAccControlBtn | Motor Speed (@MotorSpeed) | — | Click → MotorAccControlBtn_Click |
| 372 | Parameter Setting / Printer Property Settings | CheckBox MotorAccControlCheckbox | — | IsChecked=True | — |
| 375 | Parameter Setting / Printer Property Settings | ComboBox AccMotorCom | — | SelectedIndex=-1 · options 0 1.0, 1 0.8, 2 0.6, 3 0.4, 4 0.2 | — |
| 382 | Parameter Setting / Printer Property Settings | Button AccMotorBtn | Motor Acce. (@MotorAcceleration) | — | Click → AccMotorBtn_Click |
| 383 | Parameter Setting / Printer Property Settings | CheckBox AccMotorCheckbox | — | IsChecked=True | — |
| 386 | Parameter Setting / Printer Property Settings | ComboBox PrintSpeedCom | — | SelectedIndex=-1 · options 0 200mm/s, 1 250mm/s, 2 300mm/s | — |
| 391 | Parameter Setting / Printer Property Settings | Button PrintSpeedBtn | Speed (@Speed) | — | Click → PrintSpeedBtn_Click |
| 392 | Parameter Setting / Printer Property Settings | CheckBox PrintSpeedCheckbox | — | IsChecked=True | — |
| 395 | Parameter Setting / Printer Property Settings | StackPanel PropertyColumn2 | — | — | — |
| 397 | Parameter Setting / Printer Property Settings | ComboBox DensityCom | — | SelectedIndex=-1 · options 0 1, 1 2, 2 3, 3 4, 4 5, 5 6, 6 7, 7 8, 8 9, 9 10 | — |
| 398 | Parameter Setting / Printer Property Settings | Button DensityBtn | Density (@Density) | — | Click → DensityBtn_Click |
| 399 | Parameter Setting / Printer Property Settings | CheckBox DensityCheckbox | — | IsChecked=True | — |
| 402 | Parameter Setting / Printer Property Settings | ComboBox PaperOutReprintCom | — | SelectedIndex=-1 · options 0 Off (@Off), 1 On (@On) | — |
| 406 | Parameter Setting / Printer Property Settings | Button PaperOutReprintBtn | Reprint PaperOut (@ReprintPaperOut) | — | Click → PaperOutReprintBtn_Click |
| 407 | Parameter Setting / Printer Property Settings | CheckBox PaperOutReprintCheckbox | — | IsChecked=True | — |
| 410 | Parameter Setting / Printer Property Settings | ComboBox PaperWidthCom | — | SelectedIndex=-1 · options 0 58MM, 1 80MM | — |
| 414 | Parameter Setting / Printer Property Settings | Button PaperWidthBtn | Paper Width (@PaperWidth) | — | Click → PaperWidthBtn_Click |
| 415 | Parameter Setting / Printer Property Settings | CheckBox PaperWidthCheckbox | — | IsChecked=True | — |
| 418 | Parameter Setting / Printer Property Settings | ComboBox YOffsetCom | — | SelectedIndex=-1 · options 0 1.0, 1 0.5 | — |
| 422 | Parameter Setting / Printer Property Settings | Button YOffsetBtn | Vertical Offset (@VerticalOffsetUnit) | — | Click → YOffsetBtn_Click |
| 423 | Parameter Setting / Printer Property Settings | CheckBox YOffsetCheckbox | — | IsChecked=True | — |
| 426 | Parameter Setting / Printer Property Settings | ComboBox MACShowCom | — | SelectedIndex=-1 · options 0 Decimal (@Decimal), 1 Hexadecimal (@Hexadecimal) | — |
| 430 | Parameter Setting / Printer Property Settings | Button MACShowBtn | Mac Display (@MacAddreessDisplay) | — | Click → MACShowBtn_Click |
| 431 | Parameter Setting / Printer Property Settings | CheckBox MACShowCheckbox | — | IsChecked=True | — |
| 434 | Parameter Setting / Printer Property Settings | ComboBox QRCodeCom | — | SelectedIndex=-1 · options 0 Off (@Off), 1 On (@On) | — |
| 438 | Parameter Setting / Printer Property Settings | Button QRCodeBtn | QRCode (@QRCode) | — | Click → QRCodeBtn_Click |
| 439 | Parameter Setting / Printer Property Settings | CheckBox QRCodeCheckbox | — | IsChecked=True | — |
| 442 | Parameter Setting / Printer Property Settings | ComboBox LogoPrintControlCom | — | SelectedIndex=-1 · options 0 Not Print Logo (@NotPrintLogo), 1 Print Logo (@PrintTestLogo) | — |
| 446 | Parameter Setting / Printer Property Settings | Button LogoPrintControlBtn | PrintTest With Logo (@PrintTestLogoSetting) | — | Click → LogoPrintControlBtn_Click |
| 447 | Parameter Setting / Printer Property Settings | CheckBox LogoPrintControlCheckbox | — | IsChecked=True | — |
| 452 | Parameter Setting / Printer Property Settings | ComboBox DIPSwitchCom | — | SelectedIndex=-1 · options 0 Software DIP (@SoftwareDIP), 1 Hardware DIP (@HardwareDIP) | — |
| 456 | Parameter Setting / Printer Property Settings | Button DIPSwitchBtn | DIP Switch (@DIPSwitch) | — | Click → DIPSwitchBtn_Click |
| 457 | Parameter Setting / Printer Property Settings | CheckBox DIPSwitchCheckbox | — | IsChecked=True | — |
| 459 | Parameter Setting / Printer Property Settings | GroupBox DIPGroupBox | Software DIP Setting (@SoftwareDIPSetting) | enabled initially, changes on DIPSwitch write | — |
| 460 | Parameter Setting / Printer Property Settings / Software DIP Setting | StackPanel DipSettingStackPanel | — | — | — |
| 462 | Parameter Setting / Printer Property Settings / Software DIP Setting | CheckBox CutterCheckBox | Cutter (@Cutter) | — | Checked → CheckBoxChanged, Unchecked → CheckBoxChanged |
| 463 | Parameter Setting / Printer Property Settings / Software DIP Setting | Label CutterLabel | — | runtime Enable @Enable | — |
| 466 | Parameter Setting / Printer Property Settings / Software DIP Setting | CheckBox BeepCheckBox | Beeper (@Beeper) | — | Checked → CheckBoxChanged, Unchecked → CheckBoxChanged |
| 467 | Parameter Setting / Printer Property Settings / Software DIP Setting | Label BeepLabel | — | runtime Disable @Disable | — |
| 470 | Parameter Setting / Printer Property Settings / Software DIP Setting | CheckBox DensityCheckBox | Density (@DensityDIP) | — | Checked → CheckBoxChanged, Unchecked → CheckBoxChanged |
| 471 | Parameter Setting / Printer Property Settings / Software DIP Setting | Label DensityLabel | — | runtime Normal @Normal | — |
| 474 | Parameter Setting / Printer Property Settings / Software DIP Setting | CheckBox ChineseForbiddenCheckBox | Chinese Prohibited (@ChineseProhibited) | — | Checked → CheckBoxChanged, Unchecked → CheckBoxChanged |
| 475 | Parameter Setting / Printer Property Settings / Software DIP Setting | Label ChineseForbiddenLabel | — | runtime No @No | — |
| 478 | Parameter Setting / Printer Property Settings / Software DIP Setting | CheckBox CharNumberCheckBox | 48/42 Characters (@LineCharacters) | — | Checked → CheckBoxChanged, Unchecked → CheckBoxChanged |
| 479 | Parameter Setting / Printer Property Settings / Software DIP Setting | Label CharNumberLabel | — | runtime 48 @48 | — |
| 482 | Parameter Setting / Printer Property Settings / Software DIP Setting | CheckBox CashboxCheckBox | Drawer (@Drawer) | — | Checked → CheckBoxChanged, Unchecked → CheckBoxChanged |
| 483 | Parameter Setting / Printer Property Settings / Software DIP Setting | Label CashboxLabel | — | runtime Disable @OpenNotCut | — |
| 485 | Parameter Setting / Printer Property Settings / Software DIP Setting | Label  | Baud Rate (@BaudRateDIP) | — | — |
| 486 | Parameter Setting / Printer Property Settings / Software DIP Setting | ComboBox DIPBaudRateCom | — | options 0 19200, 1 9600, 2 115200, 3 38400 · runtime −1 | — |
| 492 | Parameter Setting / Printer Property Settings / Software DIP Setting | Button DIPSettingBtn | Set DIP (@SetDIP) | — | Click → DIPSettingBtn_Click |
| 496 | Parameter Setting / Printer Property Settings | ComboBox HeadCloseCutCom | — | SelectedIndex=0 · options 0 Not Cut (@NotCut), 1 Cut (@CutPara) | — |
| 500 | Parameter Setting / Printer Property Settings | Button HeadCloseCutBtn | HeadClose Cut (@AutomaticallyCut) | — | Click → HeadCloseCutBtn_Click |
| 501 | Parameter Setting / Printer Property Settings | CheckBox HeadCloseCutCheckbox | — | IsChecked=True | — |
| 510 | Tabs | TabItem  | NV Logo (@NVLogo) | — | — |
| 511 | NV Logo | StackPanel NVlLogoTab | — | — | — |
| 514 | NV Logo | Button OpenImgFileBtn | Open Image Files (@OpendImages) | — | Click → OpenImgFileBtn_Click |
| 515 | NV Logo | TextBox OpenImgNoTxt | — | disabled | — |
| 516 | NV Logo | Label  | Images Has Been Opened (@ImagesHasBeenOpened) | — | — |
| 517 | NV Logo | Button CleanGalleryBtn | Clear All Images (@ClearAllImages) | — | Click → CleanGalleryBtn_Click |
| 519 | NV Logo | GroupBox  | Logo Preview (@ShowPic) | — | — |
| 520 | NV Logo / Logo Preview | ScrollViewer  | — | VerticalScrollBarVisibility=Auto | — |
| 521 | NV Logo / Logo Preview | Canvas NVlogoImg | — | — | — |
| 526 | NV Logo | Button DonwaldLogoBtn | Download Logo (@DonwaldLogo) | — | Click → DonwaldLogoBtn_Click |
| 527 | NV Logo | Button ClearLogoBtn | Clear Logo (@ClearLogo) | — | Click → ClearLogoBtn_Click |
| 529 | NV Logo | GroupBox  | NV Logo Parameter Setting (@LogoSetting) | — | — |
| 531 | NV Logo / NV Logo Parameter Setting | RadioButton SingleWidthandHeightRadio | Single Width Height (@SingleWidthandHeight) | GroupName=NVRadio · IsChecked=True | — |
| 532 | NV Logo / NV Logo Parameter Setting | RadioButton DoubleWidthRadio | Double Width (@DoubleWidth) | GroupName=NVRadio | — |
| 533 | NV Logo / NV Logo Parameter Setting | RadioButton DoubleHeightRadio | Double Height (@DoubleHeight) | GroupName=NVRadio | — |
| 534 | NV Logo / NV Logo Parameter Setting | RadioButton DoubleWidthandHeightRadio | Double Width Height (@DoubleWidthandHeight) | GroupName=NVRadio | — |
| 536 | NV Logo / NV Logo Parameter Setting | Label  | # (@Ordinal) | — | — |
| 537 | NV Logo / NV Logo Parameter Setting | TextBox NVLogoPieceTXT | 1 | — | — |
| 538 | NV Logo / NV Logo Parameter Setting | Label  | piece (@piece) | — | — |
| 540 | NV Logo / NV Logo Parameter Setting | Button PrintLogoBtn | Print Logo (@PrintLogo) | — | Click → PrintLogoBtn_Click |
| 545 | Tabs | TabItem  | BLine Settings (@BLineSetting) | Collapsed | — |
| 546 | BLine Settings | StackPanel BlineTab | — | Collapsed | — |
| 558 | BLine Settings | Button  | BLine Bill Max Length (@SetBLineBillMaxLen) | Collapsed | — |
| 559 | BLine Settings | TextBox SetBLineBillMaxLenTxt | — | Collapsed | — |
| 560 | BLine Settings | Label  | mm | Collapsed | — |
| 561 | BLine Settings | Button DetectBlineFeedPrintTestBtn | After BLine Detected Test Feed (@DetectBlineFeedPrintTest) | Collapsed | — |
| 564 | BLine Settings | Button  | BLine Max Width (@SetBlineMaxWidth) | Collapsed | — |
| 565 | BLine Settings | TextBox SetBlineMaxWidthTxt | — | Collapsed | — |
| 566 | BLine Settings | Label  | mm | Collapsed | — |
| 567 | BLine Settings | Button DetectBlineCutPrintTestBtn | After BLine Detected Test Cut (@DetectBlineCutPrintTest) | Collapsed | — |
| 570 | BLine Settings | Button  | BLine Detected Feed (@DetectBlineFeed) | Collapsed | — |
| 571 | BLine Settings | TextBox DetectBlineFeedTxt | — | Collapsed | — |
| 572 | BLine Settings | Label  | mm | Collapsed | — |
| 575 | BLine Settings | Button  | BLine Detected Feed and Cut (@DetectBlineFeedAndCut) | Collapsed | — |
| 576 | BLine Settings | TextBox DetectBlineFeedAndCutTxt | — | Collapsed | — |
| 577 | BLine Settings | Label  | mm | Collapsed | — |
| 582 | Tabs | TabItem  | Printer Statistics (@PrinterStatistics) | — | — |
| 584 | Printer Statistics | Label MaintainTab | Printer Statistics (@PrinterStatistics) | — | — |
| 586 | Printer Statistics | Border MaintaiTab | — | — | — |
| 599 | Printer Statistics | GroupBox  | Printer Statistics (@PrinterStatistics) | — | — |
| 602 | Printer Statistics / Printer Statistics | Label  | Paper Feeded Lines (@PaperFeededLines) | — | — |
| 603 | Printer Statistics / Printer Statistics | TextBox FeedLinesTxt | — | disabled | — |
| 604 | Printer Statistics / Printer Statistics | Label  | lines (@Lines) | — | — |
| 605 | Printer Statistics / Printer Statistics | CheckBox FeedLinesCheckbox | — | — | — |
| 608 | Printer Statistics / Printer Statistics | Label  | Printed Lines (@PrintedLines) | — | — |
| 609 | Printer Statistics / Printer Statistics | TextBox PrintedLinesTxt | — | disabled | — |
| 610 | Printer Statistics / Printer Statistics | Label  | lines (@Lines) | — | — |
| 611 | Printer Statistics / Printer Statistics | CheckBox PrintedLinesCheckbox | — | — | — |
| 614 | Printer Statistics / Printer Statistics | Label  | Paper Cuting Times (@PaperCutingTimes) | — | — |
| 615 | Printer Statistics / Printer Statistics | TextBox CutPaperTimesTxt | — | disabled | — |
| 616 | Printer Statistics / Printer Statistics | Label  | times (@Times) | — | — |
| 617 | Printer Statistics / Printer Statistics | CheckBox CutPaperTimesCheckbox | — | — | — |
| 620 | Printer Statistics / Printer Statistics | Label  | Head Open Times (@HeadOpenTimes) | — | — |
| 621 | Printer Statistics / Printer Statistics | TextBox HeadOpenTimesTxt | — | disabled | — |
| 622 | Printer Statistics / Printer Statistics | Label  | times (@Times) | — | — |
| 623 | Printer Statistics / Printer Statistics | CheckBox HeadOpenTimesCheckbox | — | — | — |
| 626 | Printer Statistics / Printer Statistics | Label  | Paper Out Times (@PaperOutTimes) | — | — |
| 627 | Printer Statistics / Printer Statistics | TextBox PaperOutTimesTxt | — | disabled | — |
| 628 | Printer Statistics / Printer Statistics | Label  | times (@Times) | — | — |
| 629 | Printer Statistics / Printer Statistics | CheckBox PaperOutTimesCheckbox | — | — | — |
| 631 | Printer Statistics / Printer Statistics | Button PrinterInfoReadBtn | Load (@Load) | — | Click → PrinterInfoReadBtn_Click |
| 633 | Printer Statistics / Printer Statistics | Button SelectAllBtn | Select All (@SelectAll) | — | Click → SelectAllBtn_Click |
| 634 | Printer Statistics / Printer Statistics | Button CLeanPrinterInfoBtn | Clear All (@ClearAll) | — | Click → CLeanPrinterInfoBtn_Click |
| 638 | Printer Statistics | GroupBox  | Printer Status Information (@PrinterStatusInformation) | — | — |
| 640 | Printer Statistics / Printer Status Information | Label  | Printer Status (@PrinterStatus) | — | — |
| 641 | Printer Statistics / Printer Status Information | TextBox PrinterStatusText | — | disabled · TextWrapping=Wrap · VerticalScrollBarVisibility=Auto | — |
| 643 | Printer Statistics / Printer Status Information | TextBlock  | Power Supply Voltage (@PowerSupplyVoltage) | — | — |
| 644 | Printer Statistics / Printer Status Information | TextBox voltageTxt | — | disabled | — |
| 645 | Printer Statistics / Printer Status Information | TextBlock  | V | — | — |
| 648 | Printer Statistics / Printer Status Information | TextBlock  | TPH Temperature (@TPHTemperature) | — | — |
| 649 | Printer Statistics / Printer Status Information | TextBox temperatureTxt | — | disabled | — |
| 650 | Printer Statistics / Printer Status Information | TextBlock  | degree (@degree) | — | — |
| 652 | Printer Statistics / Printer Status Information | Button PrinterStatusQueryBtn | Load (@Load) | — | Click → PrinterStatusQueryBtn_Click |
| 655 | Printer Statistics | GroupBox  | Test (@Test) | — | — |
| 657 | Printer Statistics / Test | Button PrintTest_S_Maintanin | Test Page(Short) (@TestPageShort) | — | Click → PrintTest_S_Maintanin_Click |
| 658 | Printer Statistics / Test | Button PrintTest_L_Maintanin | Test Page(Long) (@TestPageLong) | — | Click → PrintTest_L_Maintanin_Click |
| 659 | Printer Statistics / Test | Button PrintTest_EVEN_Maintanin | Print Even Test (@PrintEvenTest) | — | Click → PrintTest_EVEN_Maintanin_Click |
| 661 | Printer Statistics / Test | TextBox CutTimes_Maintanin_Txt | — | — | — |
| 662 | Printer Statistics / Test | Button CutTimes_Maintanin_Btn | Continuous Cutting (@ContinuousCutting) | — | Click → CutTimes_Maintanin_Btn_Click |
| 664 | Printer Statistics / Test | Button BeepTest_Maintanin_Btn | Beeper Test (@BeeperTest) | — | Click → BeepTest_Maintanin_Btn_Click |
| 665 | Printer Statistics / Test | Button OpenCashBox_Maintanin_Btn | Open Drawer (@OpenDrawer) | — | Click → OpenCashBox_Maintanin_Btn_Click |
| 668 | Printer Statistics / Test | CheckBox CMDQRCode_Maintanin_Checkbox | QRCode (@QRCodePrinterInfo) | — | — |
| 669 | Printer Statistics / Test | CheckBox CMDGeneral_Maintanin_Checkbox | GeneralCommand (@GeneralCommand) | — | — |
| 670 | Printer Statistics / Test | CheckBox CMDPage_Maintanin_Checkbox | Page Mode (@PageMode) | — | — |
| 672 | Printer Statistics / Test | Button CMDTest_Maintanin_Btn | Command Test (@CommandTest) | — | Click → CMDTest_Maintanin_Btn_Click |
| 673 | Printer Statistics / Test | TextBlock  | Command Test (@CommandTest) | TextWrapping=Wrap | — |
| 678 | Printer Statistics | GroupBox  | Advanced tests · 高级测试 | Collapsed | — |
| 680 | Printer Statistics / Advanced tests | Button SDRAMTestBtn | SDRAM test · SDRAM测试 | Collapsed | Click → SDRAMTestBtn_Click |
| 681 | Printer Statistics / Advanced tests | Button FlashTestBtn | Flash test · FLASH测试 | Collapsed | Click → FlashTestBtn_Click |
| 682 | Printer Statistics / Advanced tests | Label  | Success means one beep · 测试成功：蜂鸣器鸣叫一声 | Collapsed | — |
| 683 | Printer Statistics / Advanced tests | Label  | Failure means three beeps · 测试失败：蜂鸣器鸣叫三声 | Collapsed | — |
| 686 | Printer Statistics | GroupBox  | WIFI/Bluetooth (@WIFIBTTitle) | — | — |
| 688 | Printer Statistics / WIFI/Bluetooth | Label  | Bluetooth Name： (@BTName) | — | — |
| 689 | Printer Statistics / WIFI/Bluetooth | TextBox BTName_Txt | — | — | — |
| 690 | Printer Statistics / WIFI/Bluetooth | Button BTName_Btn | Get Bluetooth Name (@LoadBTName) | — | Click → BTName_Btn_Click |
| 691 | Printer Statistics / WIFI/Bluetooth | Label  | WIFI Name： (@WIFIName) | — | — |
| 692 | Printer Statistics / WIFI/Bluetooth | TextBox WIFIName_Txt | — | — | — |
| 694 | Printer Statistics / WIFI/Bluetooth | Button WIFINameLoad_Btn | Load (@Load) | — | Click → WIFINameLoad_Btn_Click |
| 695 | Printer Statistics / WIFI/Bluetooth | Button WIFINameWirte_Btn | Set (@Set) | — | Click → WIFINameWirte_Btn_Click |
| 697 | Printer Statistics / WIFI/Bluetooth | Label  | WIFI Password： (@WIFIPwd) | — | — |
| 698 | Printer Statistics / WIFI/Bluetooth | TextBox WIFIPwd_Txt | — | — | — |
| 700 | Printer Statistics / WIFI/Bluetooth | Button WIFIPwdLoad_Btn | Load (@Load) | — | Click → WIFIPwdLoad_Btn_Click |
| 701 | Printer Statistics / WIFI/Bluetooth | Button WIFIPwdWrite_Btn | Set (@Set) | — | Click → WIFIPwdWrite_Btn_Click |
| 709 | Tabs | TabItem  | Factory production · 工厂生产 | Collapsed | — |
| 710 | Factory production | Border FactoryTab | — | Collapsed | — |
| 720 | Factory production | GroupBox  | Tests · 测试 | Collapsed | — |
| 722 | Factory production / Tests | Button PrintTest_S | Short self-test · 自检页(短) | Collapsed | Click → PrintTest_S_Click |
| 723 | Factory production / Tests | Button PrintTest_L | Long self-test · 自检页(长) | Collapsed | Click → PrintTest_L_Click |
| 724 | Factory production / Tests | Button PrintTest_EVEN | Print uniformity test · 打印均匀测试 | Collapsed | Click → PrintTest_EVEN_Click |
| 726 | Factory production / Tests | TextBox CutTimesTxt | — | Collapsed | — |
| 727 | Factory production / Tests | Button CutTimesBtn | Continuous cutting · 连续切纸 | Collapsed | Click → CutTimesBtn_Click |
| 729 | Factory production / Tests | Button BeepTestBtn | Beeper test · 蜂鸣器测试 | Collapsed | Click → BeepTestBtn_Click |
| 730 | Factory production / Tests | Button OpenCashBoxBtn | Open drawer · 打开钱箱 | Collapsed | Click → OpenCashBoxBtn_Click |
| 733 | Factory production / Tests | CheckBox CMDQRCodeCheckbox | QR code · 二维码 | Collapsed | — |
| 734 | Factory production / Tests | CheckBox CMDGeneralCheckbox | General commands · 通用指令 | Collapsed | — |
| 735 | Factory production / Tests | CheckBox CMDPageCheckbox | Page mode · 页模式 | Collapsed | — |
| 737 | Factory production / Tests | Button CMDTestBtn | Command test · 指令测试 | Collapsed | Click → CMDTestBtn_Click |
| 742 | Factory production | GroupBox  | Machine information · 机器信息 | Collapsed | — |
| 744 | Factory production / Machine information | Label  | Machine serial number · 机器序列号: | Collapsed | — |
| 745 | Factory production / Machine information | TextBox PrinterSNFacTxt | — | Collapsed | — |
| 746 | Factory production / Machine information | Label PrinterModuleFac | GP80250   V1.0：2020-01-10  | Collapsed | — |
| 748 | Factory production / Machine information | Button RoadPrinterSNFacBtn | Read information · 读取信息 | Collapsed | Click → RoadPrinterSNFacBtn_Click |
| 749 | Factory production / Machine information | Button SetPrinterSNFacBtn | Set serial number · 设置序列号 | Collapsed | Click → SetPrinterSNFacBtn_Click |
| 753 | Factory production | Button FactoryDefaultBtn | Factory default · 出厂设置 | Collapsed | Click → FactoryDefaultBtn_Click |
| 759 | Tabs | TabItem  | Firmware Upgrade (@FWUpdate) | — | — |
| 761 | Firmware Upgrade | Label FWUpdateTab | Firmware Upgrade (@FWUpdate) | — | MouseLeftButtonDown → FWUpdateTab_MouseLeftButtonDown |
| 763 | Firmware Upgrade | Border FWUpgradeTab | — | — | — |
| 766 | Firmware Upgrade | Label  | HID Device Connection Status (@HIDDeviceConnectionStatus) | — | — |
| 767 | Firmware Upgrade | TextBox DeviceStatusTxt | — | — | — |
| 768 | Firmware Upgrade | Button ReconnectBtn | Connect to Another Printer(Reconnect) (@ReconnectAnother) | see Firmware for runtime gating | Click → ReconnectBtn_Click |
| 771 | Firmware Upgrade | TextBox FilePathTxt | — | — | — |
| 772 | Firmware Upgrade | Button OpenFWfileBtn | Open File (@OpenFile) | see Firmware for runtime gating | Click → OpenFWfileBtn_Click |
| 774 | Firmware Upgrade | GroupBox  | Parse Data (@ParseData) | — | — |
| 776 | Firmware Upgrade / Parse Data | ProgressBar ReadFileProgress | — | — | — |
| 778 | Firmware Upgrade / Parse Data | Label  | Status: (@Status) | — | — |
| 779 | Firmware Upgrade / Parse Data | Label StatusLabel | — | — | — |
| 780 | Firmware Upgrade / Parse Data | Label  | Address: (@Address) | Collapsed | — |
| 781 | Firmware Upgrade / Parse Data | Label AddrLabel | — | Collapsed | — |
| 782 | Firmware Upgrade / Parse Data | Label  | File Size: (@FileSize) | Collapsed | — |
| 783 | Firmware Upgrade / Parse Data | Label CodeSizeLabel | — | Collapsed | — |
| 784 | Firmware Upgrade / Parse Data | Label  | Time: (@Time) | — | — |
| 785 | Firmware Upgrade / Parse Data | TextBox ConverTimeTxt | — | — | — |
| 786 | Firmware Upgrade / Parse Data | Label  | Seconds (@Seconds) | — | — |
| 790 | Firmware Upgrade | GroupBox  | Download Data (@DownloadData) | — | — |
| 793 | Firmware Upgrade / Download Data | ProgressBar DownloadProgress | — | — | — |
| 794 | Firmware Upgrade / Download Data | Button DownloadFWBtn | Download Firmware (@DownloadFirmware) | see Firmware for runtime gating | Click → DownloadFWBtn_Click |
| 797 | Firmware Upgrade / Download Data | Label  | Status: (@Status) | — | — |
| 798 | Firmware Upgrade / Download Data | Label WriteStatusLabel | — | — | — |
| 799 | Firmware Upgrade / Download Data | Label  | Time: (@Time) | — | — |
| 800 | Firmware Upgrade / Download Data | TextBox DownloadTimeTxt | — | — | — |
| 801 | Firmware Upgrade / Download Data | Label  | Seconds (@Seconds) | — | — |
| 811 | Status strip | Label  | System Status: (@SystemStatus) | — | — |
| 812 | Status strip | TextBox SysStatusText | — | disabled | — |
| 813 | Status strip | Button StatusMonitorBtn | Start Real-Time Status Query (@StartStatusMonitor) | — | Click → StatusMonitorBtn_Click |
| 814 | Status strip | Label StatusMonitorLabel | — | — | — |
| 2 | Dialog | Window  | — | — | — |
| 3 | Dialog | GroupBox  | Login · 登入 (@PwdTitle) | — | — |
| 6 | Dialog | Image  | Images/ic_error.png | — | — |
| 7 | Dialog | Label DiaglogLabel | — | runtime Enter the administrator password (@EnterAdminPwd) | — |
| 9 | Dialog | TextBox PwdTextBox | — | — | — |
| 11 | Dialog | Button  | OK · 確定 (@ok) | IsDefault=True | Click → OKButton_Click |
| 12 | Dialog | Button  | Cancel · 取消 (@cancel) | — | Click → CancelButton_Click |
| 2 | IAPDialog | Window  | — | — | — |
| 5 | IAPDialog | Image  | Images/ic_error.png | — | — |
| 6 | IAPDialog | Label IAPLabel | Chip is locked, please check. (@ChipIsLocked) | — | — |

## Localized strings

All dictionary entries including unused strings. A dash in a language column marks an absent key. Eleven English entries are missing. For convenience their meanings are @PwdTitle (“Login”), @EnterAdminPwd (“Enter the administrator password”), @ok (“OK”), @cancel (“Cancel”), @EnterSnPwd (“Enter the serial number password”), @LoginSuccess (“Login successful”), @PwdError (“Incorrect password”), @Logout (“Logged out”), @NotSettingEthernetport (“Ethernet connection failed”), @AlreadyOpen (“Already open”), @CommandEmpty (“Empty command”). These glosses are supplied for the rebuild. See English (`resources/language/en-us.xaml`), Simplified Chinese (`resources/language/zh-cn.xaml`), Traditional Chinese (`resources/language/zh-tw.xaml`) and JSON (`resources/languages.json`) for exact whitespace and spelling. Codes in the last column identify call sites in addition to the form register.

| Key | English | 简体中文 | 繁體中文 | Code references |
| --- | --- | --- | --- | --- |
| WindowTitle | G80 Utility Clinet v1.7.2(r) | G80 Utility Clinet v1.7.2(r) | G80 Utility Clinet v1.7.2(r) | — |
| ConnectionInterface | Communication interface | 通讯介面 | 通訊介面 | — |
| USB | USB | USB口 | USB | — |
| RS232 | RS232 | 串口 | 串列埠 | — |
| Ethernet | Ethernet | 网口 | 乙太網路 | — |
| USBPrintingDevice | USB Printing Device | USB打印设备 | USB打印設備 | — |
| InterfacesTest | Interfaces Test | 三接口测试 | 三接口測試 | — |
| Others | Others | 其他设定 | 其他設定 | — |
| SelectLanguage | Language： | 语系切换： | 語系切換： | — |
| zhTW | Chinese(TW) | 繁体中文 | 繁體中文 | — |
| zhCN | Chinese(CN) | 简体中文 | 簡體中文 | — |
| enUS | English | 英文(美) | 英文(美) | — |
| RestartPrinter | Restart Printer | 重启打印机 | 重啟打印機 | — |
| PrinterAction | Maintainace | 维修维护 | 維修維護 | — |
| DataTransfer | Data Transfer | 数据传输 | 數據傳輸 | — |
| PrinterConfig | Parameter Setting | 参数设置 | 參數設定 | — |
| BLineSetting | BLine Settings | 黑标设置 | 黑標設定 | — |
| NVLogo | NV Logo | NV Logo | NV Logo | — |
| FWUpdate | Firmware Upgrade | 升级程序 | 韌體更新 | — |
| SendData | Send Data | 发送数据 | 發送數據 | — |
| Send | Send | 发送 | 發送 | — |
| Print | Print | 打印 | 打印 | — |
| Empty | Empty | 清空 | 清空 | — |
| HexMode | Hex Mode | 十六进制模式 | 十六進制模式 | — |
| TimedSendingInterval | Timed Sending Interval: | 定时发送间隔: | 定時發送間隔: | — |
| StartSendCmd | Start Timer | 开始定时 | 開始定時 | M.stopSendCmdTimer |
| StopSendCmd | Stop Timer | 停止定时 | 停止定時 | M.startSendCmdTimer |
| DefaultText | Enter the data needs to be printed, and click | 输入需要打印的数据，输入完成后，点击发送按键" | 輸入需要列印的資料，輸入完成後，點擊發送按鍵" | M.getTransferData |
| OperationsForAll | Operations For All Parameters | 全局操作 | 全局操作 | — |
| WarningText | Only download checked parameters to printer. | 勾选后才会下载参数到打印机中 | 勾選後才會下載參數到打印機中 | — |
| Load | Load | 读取 | 讀取 | — |
| Set | Set | 设置 | 設置 | — |
| CommunicationParameterSetting | Communication Parameter Setting | 通讯参数设置 | 通訊參數設置 | — |
| SetIP | Set IP | 设置ip地址 | 設置ip地址 | M.setParaColumn |
| SetGateway | Set Gateway | 设置网关地址 | 設置網關地址 | M.setParaColumn |
| SetMacAddress | Set Mac Addr. | 设置mac地址 | 設置mac地址 | M.setParaColumn |
| AutomaticDisconnectTime | Disconnect time | 自动断线时间 | 自動斷線時間 | M.setParaColumn |
| na | N/A | 无 | 無 | — |
| Mins | Mins | 分钟 | 分鐘 | — |
| NumberConnections | Connections | 网络连接数量 | 網絡連接數量 | M.setParaColumn |
| Client | Client | 个 | 個 | — |
| CommunicationSpeed | Net Speed | 网口通讯速度 | 網口通訊速度 | M.setParaColumn |
| DHCP | DHCP | DHCP | DHCP | M.setParaColumn |
| Static | Static | 静态DHCP | 靜態DHCP | — |
| Mode | Mode | 模式 | 模式 | — |
| USBMode | USB Mode | USB模式 | USB模式 | M.setParaColumn |
| USBPort | USB Port | USB端口 | USB端口 | M.setParaColumn |
| Fixed | Fixed | 固定 | 固定 | — |
| Unfixed | Unfixed | 不固定 | 不固定 | — |
| PrinterPropertySettings | Printer Property Settings | 打印机属性设置 | 打印機屬性設置 | — |
| CodePage | Code Page | 代码页 | 代碼頁 | — |
| SetCodePage | SetCodePage | 设置代码页 | 設置代碼頁 | M.setParaColumn |
| PrintCodePage | Print Code Page | 打印代码页 | 打印代碼頁 | — |
| SetLanguage | Set Language | 语言设置 | 語言設置 | M.setParaColumn |
| CNGB18030 | GB18030 | 简体GB18030 | 簡體GB18030 | — |
| TWBIG | BIG5 | 繁体BIG | 繁體BIG | — |
| Korean | Korean | 韩文 | 韓文 | — |
| Japanese | Japanese | 日文 | 日文 | — |
| JapaneseSHIFTJIS | Japanese SHIFT JIS | 日文SHIFT JIS | 日文SHIFT JIS | — |
| JapaneseJI | Japanese JI | 日文JI | 日文JI | — |
| FontB | FontB | FontB字体 | FontB字體 | M.setParaColumn |
| Support | Support | 支持 | 支持 | — |
| Unsupport | Unsupport | 不支持 | 不支持 | — |
| CustomizeTheFont | Customize Font | 定制字体 | 定制字體 | M.setParaColumn |
| Enabled | Enabled | 启用 | 啟用 | — |
| NotEnabled | Not Enabled | 不启用 | 不啟用 | — |
| FeedingDirection | Feed Direction | 走纸方向 | 走紙方向 | M.setParaColumn |
| MotorSpeed | Motor Speed | 马达加速 | 馬達加速 | M.setParaColumn |
| On | On | 开启 | 開啟 | — |
| Off | Off | 关闭 | 關閉 | — |
| MotorAcceleration | Motor Acce. | 马达加速度 | 馬達加速度 | M.setParaColumn |
| Speed | Speed | 打印速度 | 打印速度 | M.setParaColumn |
| DensityMode | Density Mode | 浓度模式 | 濃度模式 | — |
| High | High | 高 | 高 | — |
| Low | Low | 低 | 低 | — |
| Density | Density | 浓度调节 | 濃度調節 | M.setParaColumn |
| ReprintPaperOut | Reprint PaperOut | 纸尽重打 | 紙盡重打 | M.setParaColumn |
| PaperWidth | Paper Width | 打印纸宽 | 打印紙寬 | M.setParaColumn |
| AutomaticallyCut | HeadClose Cut | 合盖后自动切纸 | 合蓋後自動切紙 | M.setParaColumn |
| CutPara | Cut | 切纸 | 切紙 | — |
| NotCut | Not Cut | 不切纸 | 不切紙 | — |
| VerticalOffsetUnit | Vertical Offset | 垂直移动单位 | 垂直移動單位 | M.setParaColumn |
| MacAddreessDisplay | Mac Display | mac地址显示 | mac地址顯示 | M.setParaColumn |
| Decimal | Decimal | 十进制 | 十進制 | — |
| Hexadecimal | Hexadecimal | 十六进制 | 十六進制 | — |
| QRCode | QRCode | 二维码功能 | 二維碼功能 | M.setParaColumn |
| PrintTestLogoSetting | PrintTest With Logo | 自检页LOGO设置 | 自檢頁LOGO設置 | M.setParaColumn |
| PrintTestLogo | Print Logo | 自检页打印LOGO | 自檢頁打印LOGO | — |
| NotPrintLogo | Not Print Logo | 自检页不打印LOGOo | 自檢頁不打印LOGOo | — |
| DIPSwitch | DIP Switch | DIP开关 | DIP開關 | M.setParaColumn |
| HardwareDIP | Hardware DIP | 使用硬件DIP | 使用硬件DIP | — |
| SoftwareDIP | Software DIP | 不使用硬件DIP | 不使用硬件DIP | — |
| SoftwareDIPSetting | Software DIP Setting | 软件DIP设置 | 軟件DIP設置 | — |
| Cutter | Cutter | 切刀 | 切刀 | — |
| Beeper | Beeper | 蜂鸣器 | 蜂鳴器 | — |
| DensityDIP | Density | 浓度 | 濃度 | — |
| ChineseProhibited | Chinese Prohibited | 中文禁止 | 中文禁止 | — |
| LineCharacters | 48/42 Characters | 48/42字符数 | 48/42字符數 | — |
| Drawer | Drawer | 钱箱功能 | 錢箱 | — |
| BaudRateDIP | Baud Rate | 串口波特率 | 串口波特率 | — |
| SetDIP | Set DIP | 设置DIP值 | 設置DIP值 | — |
| SetCutBeepTitle | Set Cut to Beep | 切刀鸣叫设定 | 切刀鳴叫設定 | — |
| BeepEnable | Enable Beep | 鸣叫开关 | 鳴叫開關 | M.setParaColumn |
| BeepTimes | Beep Times | 鸣叫次数 | 鳴叫次數 | M.setParaColumn |
| BeepDurationg | Duration | 鸣叫时间 | 鳴叫時間 | M.setParaColumn |
| PrinterStatistics | Printer Statistics | 打印机统计信息 | 打印機統計信息 | — |
| PaperFeededLines | Paper Feeded Lines | 走纸总行数 | 走紙總行數 | — |
| PrintedLines | Printed Lines | 打印行数 | 打印行數 | — |
| PaperCutingTimes | Paper Cuting Times | 切纸次数 | 切紙次數 | — |
| HeadOpenTimes | Head Open Times | 开盖次数 | 開蓋次數 | — |
| PaperOutTimes | Paper Out Times | 缺纸次数 | 缺紙次數 | — |
| ErrorTimes | Error Times | 故障次数 | 故障次數 | — |
| Lines | lines | 行 | 行 | — |
| Times | times | 次 | 次 | — |
| PrinterStatusInformation | Printer Status Information | 打印机状态信息 | 打印機狀態信息 | — |
| PrinterStatus | Printer Status | 打印机状态 | 打印機狀態 | — |
| PowerSupplyVoltage | Power Supply Voltage | 电压电源 | 電壓電源 | — |
| TPHTemperature | TPH Temperature | 打印头温度 | 打印頭溫度 | — |
| degree | degree | 度 | 度 | — |
| Test | Test | 测试 | 測試 | — |
| TestPageShort | Test Page(Short) | 自检页(短) | 自檢頁(短) | — |
| TestPageLong | Test Page(Long) | 自检页(长) | 自檢頁(長) | — |
| PrintEvenTest | Print Even Test | 打印均匀测试 | 打印均勻測試 | — |
| ContinuousCutting | Continuous Cutting | 连续切纸 | 連續切紙 | — |
| BeeperTest | Beeper Test | 蜂鸣器测试 | 蜂鳴器測試 | — |
| OpenDrawer | Open Drawer | 打开钱箱 | 打開錢箱 | — |
| QRCodePrinterInfo | QRCode | 二维码 | 二維碼 | — |
| GeneralCommand | GeneralCommand | 通用指令 | 通用指令 | — |
| PageMode | Page Mode | 页模式 | 頁模式 | — |
| CommandTest | Command Test | — | 指令測試 | — |
| WIFIBTTitle | WIFI/Bluetooth | WIFI/蓝牙 | WIFI/藍牙 | — |
| WIFIName | WIFI Name： | WIFI名称： | WIFI名稱： | — |
| WIFIPwd | WIFI Password： | WIFI密码： | WIFI密碼： | — |
| LoadBTName | Get Bluetooth Name | 读取蓝牙名称 | 讀取藍牙名稱 | — |
| BTName | Bluetooth Name： | 蓝牙名称 | 藍牙名稱 | — |
| SetBLineBillMaxLen | BLine Bill Max Length | 设置黑标票据最大长度 | 設定黑標票據最大長度 | — |
| DetectBlineFeedPrintTest | After BLine Detected Test Feed | 检测到黑标后进行打印测试 | 檢測到黑標後吐紙列印測試 | — |
| SetBlineMaxWidth | BLine Max Width | 设置黑标最大宽度 | 設定黑標最大寬度 | — |
| DetectBlineCutPrintTest | After BLine Detected Test Cut | 检测到黑标后进行切纸测试 | 檢測到黑標後裁切列印測試 | — |
| DetectBlineFeed | BLine Detected Feed | 检测到黑标后走纸 | 檢測到黑標後吐紙 | — |
| DetectBlineFeedAndCut | BLine Detected Feed and Cut | 检测到黑标后走纸并切纸 | 檢測到黑標後吐紙並裁切 | — |
| LoadBLineSettings | Load BLine Seetings | 读取黑标设置 | 讀取黑標設定 | — |
| OpendImages | Open Image Files | 打开图片集 | 打開圖片集 | — |
| ImagesHasBeenOpened | Images Has Been Opened | 张图片 | 張圖片 | — |
| ClearAllImages | Clear All Images | 清空图片集 | 清空圖片集 | — |
| ShowPic | Logo Preview | 图片显示 | 圖片顯示 | — |
| DonwaldLogo | Download Logo | 下载Logo | 下載Logo | — |
| PrintLogo | Print Logo | 打印Logo | 打印Logo | — |
| ClearLogo | Clear Logo | 清除Logo | 清除Logo | — |
| LogoSetting | NV Logo Parameter Setting | NV Logo 参数设定 | NV Logo 參數設定 | — |
| Ordinal | # | 第 | 第 | M.OpenImgFileBtn_Click |
| piece | piece | 张 | 張 | M.OpenImgFileBtn_Click |
| SingleWidthandHeight | Single Width Height | 单倍宽高 | 單倍寬高 | — |
| DoubleWidth | Double Width | 双倍宽度 | 雙倍寬度 | — |
| DoubleHeight | Double Height | 双倍高度 | 雙倍高度 | — |
| DoubleWidthandHeight | Double Width Height | 双倍宽高 | 雙倍寬高 | — |
| HIDDeviceConnectionStatus | HID Device Connection Status | HID设备连接状况 | HID設備連接狀況 | — |
| ParseData | Parse Data | 解析文件数据 | 解析文件數據 | — |
| Address | Address: | 写入地址: | 寫入地址: | — |
| FileSize | File Size: | 代码大小: | 代碼大小: | — |
| Status | Status: | 状态: | 狀態: | M.OpenFWfileBtn_Click |
| Time | Time: | 时间: | 時間: | — |
| Seconds | Seconds | 秒 | 秒 | — |
| DownloadData | Download Data | 下载数据 | 下載數據 | — |
| DownloadFirmware | Download Firmware | 下载固件 | 下載固件 | — |
| ReconnectAnother | Connect to Another Printer(Reconnect) | 连接另一台打印机 | 連接另一台打印機 | — |
| SystemStatus | System Status: | 状态信息: | 狀態信息: | — |
| StartStatusMonitor | Start Real-Time Status Query | 启动实时状态查询 | 開啟實時狀態查詢 | M.stopStatusMonitorTimer |
| StopStatusMonitor | Stop Real-Time Status Query | 关闭实时状态查询 | 關閉實時狀態查詢 | M.startStatusMonitorTimer |
| ColumnEmpty | Some columns are empty. | 栏位空白，请输入内容 | 欄位空白，請輸入內容 | M.WriteParaSettingFIleBtn_Click, M.SetIP, M.SetGateway, M.AutoDisconnect, M.ConnectClient, M.EthernetSpeed, M.DHCPMode, M.USBMode, M.USBFixed, M.CodePageSet, M.LanguageSet, M.FontBSetting, M.CustomziedFont, M.SetDirection, M.MotorAccControl, M.AccMotor, M.PrintSpeed, M.Density, M.PaperOutReprint, M.PaperWidth, M.HeadCloseCut, M.YOffset, M.MACShow, M.QRCode, M.LogoPrintControl, M.DIPSwitch, M.CutBeepSettings, M.SetWIFIName, M.SetWIFIPWD, M.AllFunctionCollection |
| NotFoundSettingFile | File not found, load file failed! | 找不到配置文件，读取配置文件失败! | 找不到設定檔，讀取設定檔失敗! | M.LoadParaSettingFIleBtn_Click |
| ConnectTimeout | Connect Timeout | 联机逾时 | 連線逾時 | M.ConnectTest_Click, M.send3empty, M.SendCmdWithInterval, M.PrinterNowStatus, M.checkEthernetCommunitcation, M.SendCmdFail |
| GNSettingEmpty | There was an error of saving the settings last time. The file is blank. Please save the settings again! | 上次储存打印机设定有误，储存档为空白，请重新储存档案! | 上次儲存印表機設定有誤，儲存檔為空白，請重新儲存檔案! | M.LoadParaSettingFIleBtn_Click |
| CannotOpenComport | RS-232 port cannot be opened! | 无法开启串口 | 無法開啟通訊埠 | M.ConnectTest_Click, M.send3empty, M.SendCmdWithInterval, M.PrinterNowStatus, M.checkRS232Communitcation |
| NotSettingComport | Please select the RS-232 port first! | 尚未设定串口 | 尚未設定通訊埠 | M.ConnectTest_Click, M.send3empty, M.SendCmdWithInterval, M.PrinterNowStatus, M.DifferInterfaceConnectChkAndSend |
| NotReadParameterYet | Load no parameters. | 读取不到参数 | 讀取不到參數 | M.setParaColumn, M.checkIsGetData |
| ErrorEnter | Input error, try again. | 字段输入错误，请重新输入 | 欄位輸入錯誤，請重新輸入 | — |
| LessLength | 序号长度需为16个字长 | 序号长度需为16个字长 | 序號長度需為16個字長 | — |
| NotSettingUSBport | Fail to connect to USB device. | 连接USB设备失败 | 連接USB設備失敗 | M.ConnectTest_Click, M.send3empty, M.SendCmdWithInterval, M.PrinterNowStatus, M.DifferInterfaceConnectChkAndSend, M.checkUSBCommunitcation |
| USBNotRegistYet | Printer has not been registered. | 打印机尚未注册 | Printer尚未註冊 | M.getUSBSNandDescription, M.DeviceSelectUSB_SelectionChanged |
| ErrorFormat | Some columns format error. | 栏位格式错误 | 欄位格式錯誤 | M.SetIP, M.SetGateway, M.AllFunctionCollection, M.chekckEthernetIPText |
| ExceedMaxHeight | Exceeds the print height (2034), please resize it before downloading. | 图片长度超过打印范围(2034)，请缩小后再行下载 | 圖片長度超過打印範圍(2034)，請縮小後再行下載 | BitmapTool.checkBitmapRange |
| ExceedMaxWidth | Exceeds the print width (640), please reseze it before downloading. | 图片宽度超过打印范围(640)，请缩小后再行下载 | 圖片寬度超過打印範圍(640)，請縮小後再行下載 | BitmapTool.checkBitmapRange |
| ExceedMaxSize | The image size is too large, please try again after reducing it. | 图片尺寸过大，请缩小后再试 | 圖片尺寸過大，請縮小後再試 | BitmapTool.checkBitmapRange |
| ExceedMaxNumber | No more than 255 images. | 图片集不可超过255张 | 圖片集不可超過255張 | M.OpenImgFileBtn_Click |
| GalleryEmpty | Image collection is empty. | 图片集空白 | 圖片集空白 | M.AllFunctionCollection |
| PrintPieceEmpty | Empty page number. | 未输入打印张数 | 未輸入打印張數 | M.AllFunctionCollection |
| HexStringError | Hex data error. | 16进制数据错误 | 16進位資料錯誤 | M.StringToByteArray |
| FailToSend | Failed to send! | 传输失败 | 傳輸失敗 | M.isRS232CommunicateOK, M.isUSBCommunicateOK, M.isEthernetCommunicateOK |
| Reconnect | After restarting, please check the communication. | 重启后请先测试接口通讯是否正常 | 重啟後，請檢查接口通訊是否正常 | — |
| RS232Unconnect | RS232 is not connected, try communitcation test first. | 串口尚未连接，请先进行接口测试 | 串口尚未連線，請先進行接口測試 | — |
| USBUnconnect | USB is not connected, try communitcation test first. | USB尚未连接，请先进行接口测试 | USB尚未連線，請先進行接口測試 | — |
| EthernetUnconnect | Ethernet is not connected, try communitcation test first connected. | 网口尚未连接，请先进行接口测试 | Ethernet尚未連線，請先進行接口測試 | — |
| WaitforRedLight | Please wait a moment. | 请等待一段时间! | 請稍等一段時間! | M.AllFunctionCollection |
| DeviceConnected | Device connected | 设备已连接 | 設備已連接 | M.device_connect_status_ui |
| DeviceDisconnected | Device disconnected | 设备断开 | 設備斷開 | M.FWUpdateTab_MouseLeftButtonDown, M.ReconnectBtn_Click, M.device_connect_status_ui |
| UpgradeCompleted | Upgrade Completed. | 升级完成 | 升級完成 | IAP_download.download_code |
| SelectFolder | Please select the folder. | 请选择文件夹 | 請選擇文件夾 | M.OepnFileBtn_Click, M.OpenFWfileBtn_Click |
| AllFiles | All files | 所有文件 | 所有文件 | M.OepnFileBtn_Click, M.OpenFWfileBtn_Click |
| FailedOpen | Failed to open the file. | 打开文件失败 | 打開文件失敗 | M.OpenFWfileBtn_Click |
| SelectFileFirst | Please select the file first. | 请先选择文件 | 請先選擇文件 | IAP_download.hex_file_to_bin_array |
| FileError | File error, please check. | 文件错误，请检查 | 文件錯誤，請檢查 | IAP_download.hex_file_to_bin_array |
| Parsing | Parsing… | 正在解析 | 正在解析 | IAP_download.hex_file_to_bin_array |
| ParseCompleted | Parse completed. | 解析完成 | 解析完成 | IAP_download.hex_file_to_bin_array |
| ParseFirst | Please parse the file first. | 请先解析文件 | 請先解析文件 | IAP_download.download_code |
| ReadChipOption | Read chip option byte. | 读取芯片选项字节 | 讀取芯片選項字節 | IAP_download.download_code |
| FailedReadChipOption | Failed to read chip option bytes. | 读取芯片选项字节失败 | 讀取芯片選項字節失敗 | IAP_download.download_code |
| ChipIsLocked | Chip is locked, please check. | 芯片上锁，请检查 | 芯片上鎖，請檢查 | — |
| ReadChipAddress | Read chip address. | 读取芯片应用程序地址 | 讀取芯片應用程序地址 | — |
| EraseAddressFailed | Erase address failed. | 读取擦除地址失败 | 讀取擦除地址失敗 | — |
| AddressError | Address is error, please check. | 地址错误，请检查 | 地址錯誤，請檢查 | — |
| CheckChipSector | Check chip sector. | 探险芯片扇区 | 探險芯片扇區 | — |
| EraseMemoryError | Erase memory error, please check. | 擦除内存错误，请检查 | 擦除內存錯誤，請檢查 | IAP_download.download_code |
| SendingData | Sending data… | 发送代码数据 | 發送代碼數據 | IAP_download.download_code |
| BurningFailed | Burning failed, please check. | 烧写失败，请检查 | 燒寫失敗，請檢查 | IAP_download.download_code |
| UpdateToROM | Update code to ROM. | 更新代码到ROM | 更新代碼到ROM | — |
| CloseHead | Upgrading is completed and successful, please close the head and restart the printer. | 已更新成功，请关闭上盖并且重启打印机 | 已更新成功，請關閉上蓋並且重啟印表機 | IAP_download.download_code |
| BaudChangeWarning | DIP setting is completed, remember to synchronize the baud rate of communication interface. | DIP设定完成，请记得同步串口通讯的波特率 | DIP設定完成，請記得同步串口通訊的波特率 | M.DIPSetting |
| ParaSettingDone | Sending parameter setting command is complete. | 参数设置命令已传送完毕 | 參數設定命令已傳送完畢 | — |
| IPEmpty | IP address is empty,please enter the IP address first. | IP地址为空，请先输入IP地址 | IP地址未填寫，請先輸入IP地址 | M.chekckEthernetIPText |
| CanNotParse | Can't parse the file, please select another file. | 文件无法解析，请重新选择文件! | 檔案無法解析，請重新選擇檔案！ | IAP_download.hex_file_to_bin_array |
| WIFINameTooLarge | WIFI name exceeds maximum length. | WIFI名称超过长度 | WIFI名稱超過長度 | M.SetWIFIName |
| WIFIPwdTooLarge | WIFI password exceeds maximum length. | WIFI密码超过长度 | WIFI密碼超過長度 | M.SetWIFIPWD |
| Ready | Ready | 就绪 | 就緒 | M.setPrinterStatustoUI |
| HeadOpen | Head Open | 开盖 | 開蓋 | M.setPrinterStatustoUI |
| PaperOut | Paper Out | 缺纸 | 缺紙 | M.setPrinterStatustoUI |
| CutterError | Cutter Error | 切刀错误r | 切刀錯誤r | M.setPrinterStatustoUI |
| DrawerOpen | Drawer Open | 钱箱开启 | 錢箱開啟 | M.setPrinterStatustoUI |
| TPHOverheadted | TPH Overheadted | 打印头过热 | 打印頭過熱 | M.setPrinterStatustoUI |
| ErrorOccured | Error Occurred | 已发生错误 | 已發生錯誤 | M.setPrinterStatustoUI |
| Disable | Disable | 使用 | 使用 | M.DipContentChk |
| Enable | Enable | 停用 | 停用 | M.DipContentChk |
| Normal | Normal | 正常 | 正常 | M.DipContentChk |
| Dark | Dark | 较浓 | 較濃 | M.DipContentChk |
| YES | Yes | 不支持中文 | 不支持中文 | M.DipContentChk |
| No | No | 支持中文 | 支持中文 | M.DipContentChk |
| 42 | 42 | 42 | 42 | M.DipContentChk |
| 48 | 48 | 48 | 48 | M.DipContentChk |
| OpenAndCut | Enable | 开启 | 開啟 | M.DipContentChk |
| OpenNotCut | Disable | 关闭 | 關關 | M.DipContentChk |
| SelectAll | Select All | 全选 | 全選 | — |
| ClearAll | Clear All | 清除 | 清除 | — |
| OpenFile | Open File | 打开文件 | 打開文件 | — |
| NOFramework4.0 | Please install.net Framework4.0 before you execute this program. | 请先安装.Net Framework4.0方可正常执行此程序 | 請先安裝.Net Framework4.0方可正常執行此程式 | — |
| GNSettingComplete | Writing Complete! | 写入完成 | 寫入完成 | — |
| TransferTimeout | Transfer Timeout! | 传输逾时 | 傳輸逾時 | — |
| FailedSend | Failed to SEND: | 传送失败 | 傳送失敗: | — |
| ComportSetError | Comport setting error! | 串口设定错误! | 串列埠設定錯誤! | — |
| AlreadyOpen | — | 已打开 | 已打開 | — |
| EnterAdminPwd | — | 请输入管理员密码 | 請輸入管理員密碼 | M.AdminLoginBtn_Click |
| PwdTitle | — | 登入 | 登入 | — |
| ok | — | 确定 | 確定 | — |
| cancel | — | 取消 | 取消 | — |
| EnterSnPwd | — | 请输入序列号设定密码 | 請輸入序號設定密碼 | — |
| LoginSuccess | — | 登入成功 | 登入成功 | M.AdminLoginBtn_Click |
| PwdError | — | 密码错误 | 密碼錯誤 | M.AdminLoginBtn_Click |
| Logout | — | 登出 | 登出 | M.idle_timer_tick |
| CommandEmpty | — | 尚未输入指令 | — | — |
| NotSettingEthernetport | — | 连接网口失败 | 連接網口失敗 | M.ConnectTest_Click, M.send3empty, M.SendCmdWithInterval, M.PrinterNowStatus, M.checkEthernetCommunitcation |

## Exact fixed payloads

All eight byte arrays from C, in hexadecimal. Each is byte-for-byte matched to a PE static field. Spaces and line wraps are presentation only. The three CMD_TEST arrays are opaque print jobs with embedded printer commands, text and control bytes. Transmit verbatim regardless of current encoding. Raw .bin and plain .hex files are also supplied.

### CODEPAGE_PRINT_HEADER

9 bytes · `resources/payloads/CODEPAGE_PRINT_HEADER.bin` · `resources/payloads/CODEPAGE_PRINT_HEADER.hex` · SHA-256 `35efd9420033b764ca0572af8d3c51a149c384aa944a8aaca00b37d65346a7e6`

```text
1B 40 1C 2E 1B 33 6B 1B 74
```

### CODEPAGE_PRINT_SEPARATE

3 bytes · `resources/payloads/CODEPAGE_PRINT_SEPARATE.bin` · `resources/payloads/CODEPAGE_PRINT_SEPARATE.hex` · SHA-256 `2842b5b825512029a152b33bf7e79eb93ee0238afc7e951e4814774286d3fbce`

```text
1D 21 11
```

### CODEPAGE_PRINT_CHAR1

185 bytes · `resources/payloads/CODEPAGE_PRINT_CHAR1.bin` · `resources/payloads/CODEPAGE_PRINT_CHAR1.hex` · SHA-256 `772b5e057ac4e459f9f8974d17b0cfca47aef4a613ad353a098cffcafe10ae51`

```text
0A 20 20 30 31 32 33 34 35 36 37 38 39 41 42 43 44 45 46 0A 38 20 80 81 82 83 84 85 86 87 88 89
8A 8B 8C 8D 8E 8F 0A 39 20 90 91 92 93 94 95 96 97 98 99 9A 9B 9C 9D 9E 9F 0A 41 20 A0 A1 A2 A3
A4 A5 A6 A7 A8 A9 AA AB AC AD AE AF 0A 42 20 B0 B1 B2 B3 B4 B5 B6 B7 B8 B9 BA BB BC BD BE BF 0A
43 20 C0 C1 C2 C3 C4 C5 C6 C7 C8 C9 CA CB CC CD CE CF 0A 44 20 D0 D1 D2 D3 D4 D5 D6 D7 D8 D9 DA
DB DC DD DE DF 0A 45 20 E0 E1 E2 E3 E4 E5 E6 E7 E8 E9 EA EB EC ED EE EF 0A 46 20 F0 F1 F2 F3 F4
F5 F6 F7 F8 F9 FA FB FC FD FE FF 0A 1B 40 1C 2E 1B 33 50 1B 21 01 1D 21 11
```

### CODEPAGE_PRINT_CHAR2

178 bytes · `resources/payloads/CODEPAGE_PRINT_CHAR2.bin` · `resources/payloads/CODEPAGE_PRINT_CHAR2.hex` · SHA-256 `9fcd8e25a89d04981191363b6841152b26946e315a37367e6867411e1fb9c73f`

```text
0A 20 20 30 31 32 33 34 35 36 37 38 39 41 42 43 44 45 46 0A 38 20 80 81 82 83 84 85 86 87 88 89
8A 8B 8C 8D 8E 8F 0A 39 20 90 91 92 93 94 95 96 97 98 99 9A 9B 9C 9D 9E 9F 0A 41 20 A0 A1 A2 A3
A4 A5 A6 A7 A8 A9 AA AB AC AD AE AF 0A 42 20 B0 B1 B2 B3 B4 B5 B6 B7 B8 B9 BA BB BC BD BE BF 0A
43 20 C0 C1 C2 C3 C4 C5 C6 C7 C8 C9 CA CB CC CD CE CF 0A 44 20 D0 D1 D2 D3 D4 D5 D6 D7 D8 D9 DA
DB DC DD DE DF 0A 45 20 E0 E1 E2 E3 E4 E5 E6 E7 E8 E9 EA EB EC ED EE EF 0A 46 20 F0 F1 F2 F3 F4
F5 F6 F7 F8 F9 FA FB FC FD FE FF 0A 1D 56 42 00 1B 40
```

### PRINT_EVEN_TEST

650 bytes · `resources/payloads/PRINT_EVEN_TEST.bin` · `resources/payloads/PRINT_EVEN_TEST.hex` · SHA-256 `30ac1c69fb6a4b3974feffb20276b0ba5375b1055d0eb61d9207241da487d2ee`

```text
23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 53 74 61 72 74 20 4C 69 6E 65 23 23 23
23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 0D 0A 23 23 23 23 23 23 23 23 23 23 23 23 23 23
23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23
23 23 0D 0A 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38
39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 0D 0A 31 32 33 34 35 36 37 38 39 30
31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32
33 34 35 36 37 38 0D 0A 41 42 43 44 45 46 47 48 49 4A 4B 4C 4D 4E 4F 50 51 52 53 54 55 56 57 58
59 5A 41 42 43 44 45 46 47 48 49 4A 4B 4C 4D 4E 4F 50 51 52 53 54 55 56 0D 0A 41 42 43 44 45 46
47 48 49 4A 4B 4C 4D 4E 4F 50 51 52 53 54 55 56 57 58 59 5A 41 42 43 44 45 46 47 48 49 4A 4B 4C
4D 4E 4F 50 51 52 53 54 55 56 0D 0A 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23
23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 0D 0A 31 32
33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34
35 36 37 38 39 30 31 32 33 34 35 36 37 38 0D 0A 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36
37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38
0D 0A 41 42 43 44 45 46 47 48 49 4A 4B 4C 4D 4E 4F 50 51 52 53 54 55 56 57 58 59 5A 41 42 43 44
45 46 47 48 49 4A 4B 4C 4D 4E 4F 50 51 52 53 54 55 56 0D 0A 41 42 43 44 45 46 47 48 49 4A 4B 4C
4D 4E 4F 50 51 52 53 54 55 56 57 58 59 5A 41 42 43 44 45 46 47 48 49 4A 4B 4C 4D 4E 4F 50 51 52
53 54 55 56 0D 0A 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23
23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 23 0D 0A 23 23 23 23 23 23 23 23
23 23 23 23 23 23 23 23 23 23 23 23 23 45 6E 64 20 4C 69 6E 65 23 23 23 23 23 23 23 23 23 23 23
23 23 23 23 23 23 23 23 0D 0A
```

### CMD_TEST_QRCODE

798 bytes · `resources/payloads/CMD_TEST_QRCODE.bin` · `resources/payloads/CMD_TEST_QRCODE.hex` · SHA-256 `1f13d43cf92c7c399735cb62046ba940275a7f451d263c29eff81af8dce1df09`

```text
CA BE C0 FD A3 BA 51 52 43 6F 64 65 0A 1D 28 6B 04 00 31 41 32 00 1D 28 6B 03 00 31 43 01 1D 28
6B 03 00 31 45 30 1D 28 6B 1F 00 31 50 30 B9 E3 D6 DD D6 DC C1 A2 B9 A6 B5 A5 C6 AC BB FA B7 A2
D5 B9 D3 D0 CF DE B9 AB CB BE 1D 28 6B 03 00 31 51 30 1B 4A 30 CA BE C0 FD A3 BA 51 52 43 6F 64
65 0A 1D 28 6B 03 00 31 43 02 1D 28 6B 03 00 31 45 30 1D 28 6B 0D 00 31 50 30 30 31 32 33 34 35
36 37 38 39 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4 DA C8 DD 3A 30 31 32 33 34 35 36 37 38
39 0A 1D 28 6B 03 00 31 43 03 1D 28 6B 03 00 31 45 30 1D 28 6B 0D 00 31 50 30 30 31 32 33 34 35
36 37 38 39 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4 DA C8 DD 3A 30 31 32 33 34 35 36 37 38
39 0A 1D 28 6B 03 00 31 43 04 1D 28 6B 03 00 31 45 30 1D 28 6B 0D 00 31 50 30 30 31 32 33 34 35
36 37 38 39 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4 DA C8 DD 3A CD F8 D6 B7 0A 1D 28 6B 03
00 31 43 05 1D 28 6B 1B 00 31 50 30 68 74 74 70 3A 2F 2F 77 77 77 2E 67 61 69 6E 73 63 68 61 2E
63 6F 6D 2F 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4 DA C8 DD 3A 48 65 6C 6C 6F 20 57 6F 72
6C 64 21 0A 1D 28 6B 03 00 31 43 07 1D 28 6B 14 00 31 50 30 48 65 6C 6C 6F 20 77 6F 72 6C 64 21
C4 E3 BA C3 21 1D 28 6B 03 00 31 51 30 CA BE C0 FD A3 BA 51 52 43 6F 64 65 0A 1D 28 6B 04 00 31
41 32 00 1D 28 6B 03 00 31 43 08 1D 28 6B 03 00 31 45 30 1D 28 6B 1F 00 31 50 30 B9 E3 D6 DD D6
DC C1 A2 B9 A6 B5 A5 C6 AC BB FA B7 A2 D5 B9 D3 D0 CF DE B9 AB CB BE 1D 28 6B 03 00 31 51 30 1B
4A 30 CA BE C0 FD A3 BA 51 52 43 6F 64 65 0A 1D 28 6B 03 00 31 43 09 1D 28 6B 03 00 31 45 30 1D
28 6B 0D 00 31 50 30 30 31 32 33 34 35 36 37 38 39 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4
DA C8 DD 3A 30 31 32 33 34 35 36 37 38 39 0A 1D 28 6B 03 00 31 43 0A 1D 28 6B 03 00 31 45 30 1D
28 6B 0D 00 31 50 30 30 31 32 33 34 35 36 37 38 39 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4
DA C8 DD 3A 30 31 32 33 34 35 36 37 38 39 0A 1D 28 6B 03 00 31 43 0B 1D 28 6B 03 00 31 45 30 1D
28 6B 0D 00 31 50 30 30 31 32 33 34 35 36 37 38 39 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4
DA C8 DD 3A CD F8 D6 B7 0A 1D 28 6B 03 00 31 43 0C 1D 28 6B 1B 00 31 50 30 68 74 74 70 3A 2F 2F
77 77 77 2E 67 61 69 6E 73 63 68 61 2E 63 6F 6D 2F 1D 28 6B 03 00 31 51 30 51 52 43 6F 64 65 C4
DA C8 DD 3A 48 65 6C 6C 6F 20 57 6F 72 6C 64 21 0A 1D 28 6B 03 00 31 43 0D 1D 28 6B 14 00 31 50
30 48 65 6C 6C 6F 20 77 6F 72 6C 64 21 C4 E3 BA C3 21 1D 28 6B 03 00 31 51 30 1D 56 42 00
```

### CMD_TEST_GENERAL

5622 bytes · `resources/payloads/CMD_TEST_GENERAL.bin` · `resources/payloads/CMD_TEST_GENERAL.hex` · SHA-256 `e086c704522ec7a7d4cbe67c7ca3cd3293b6416eeb68a56e8027193440ec99c6`

```text
1B 2E 01 1B 40 1D 42 01 1D 57 00 02 1B 21 80 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36
37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 0A 09 48 09 48 09 48 09
48 0A 1B 44 0A 14 1E 00 09 48 09 48 09 48 09 48 0A 0A 0A 1B 40 1C 43 01 42 65 67 69 6E 30 0A 1B
33 00 B4 F2 D3 A1 B2 A2 BB BB D0 D0 20 32 20 B4 CE 0A 0A 45 6E 64 0A 1B 40 42 65 67 69 6E 33 30
0A 1B 33 1E B4 F2 D3 A1 B2 A2 BB BB D0 D0 20 32 20 B4 CE 0A 0A 45 6E 64 0A 1B 40 42 65 67 69 6E
36 30 0A 1B 33 3C B4 F2 D3 A1 B2 A2 BB BB D0 D0 20 32 20 B4 CE 0A 0A 45 6E 64 0A 1B 40 42 65 67
69 6E 39 30 0A 1B 33 5A B4 F2 D3 A1 B2 A2 BB BB D0 D0 20 32 20 B4 CE 0A 0A 45 6E 64 0A 1B 40 42
65 67 69 6E 31 32 30 0A 1B 33 78 B4 F2 D3 A1 B2 A2 BB BB D0 D0 20 32 20 B4 CE 0A 0A 45 6E 64 0A
1B 40 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38 39 30
31 32 33 34 35 36 37 38 39 30 31 32 0A 1B 20 0C C9 E8 D6 C3 D7 D6 B7 FB D3 D2 BC E4 BE E0 CE AA
30 30 30 30 31 32 0A 1B 20 18 C9 E8 D6 C3 D7 D6 B7 FB D3 D2 BC E4 BE E0 CE AA 30 30 30 30 32 34
0A 1B 20 64 C9 E8 D6 C3 D7 D6 B7 FB D3 D2 BC E4 BE E0 CE AA 30 30 31 30 30 0A 1B 20 C8 C9 E8 D6
C3 D7 D6 B7 FB D3 D2 BC E4 BE E0 CE AA 30 30 32 30 30 0A 1B 40 C9 E8 D6 C3 D7 D6 B7 FB D3 D2 BC
E4 BE E0 45 53 43 40 30 30 0A 1B 20 00 C9 E8 D6 C3 D7 D6 B7 FB D3 D2 BC E4 BE E0 CE AA 30 30 30
30 30 30 0A 45 53 43 20 21 20 6E 20 C9 E8 D6 C3 D7 D6 B7 FB B4 F2 D3 A1 B7 BD CA BD 0A 1B 21 01
D7 D6 CC E5 42 20 46 6F 6E 74 20 42 28 39 2A 31 37 29 1B 21 00 D7 D6 CC E5 41 20 46 6F 6E 74 20
41 28 31 32 2A 32 34 29 0A 1B 21 08 BC D3 B4 D6 B4 F2 D3 A1 20 45 6D 70 68 61 73 69 7A 65 64 0A
1B 21 10 B1 B6 B8 DF B4 F2 D3 A1 20 48 65 69 67 68 74 0A 1B 21 20 B1 B6 BF ED B4 F2 D3 A1 20 57
69 64 74 68 0A 1B 21 30 B1 B6 B8 DF BF ED B4 F2 D3 A1 20 48 65 69 67 74 68 20 57 69 64 74 68 0A
1B 21 80 CF C2 BB AE CF DF B4 F2 D3 A1 20 55 6E 64 65 72 6C 69 6E 65 0A 1B 21 B8 B1 B6 B8 DF BF
ED BC B0 CF C2 BB AE CF DF B4 F2 D3 A1 20 48 65 69 67 74 68 20 57 69 64 74 68 20 55 6E 64 65 72
6C 69 6E 65 0A 1B 21 00 D5 FD B3 A3 B4 F3 D0 A1 B4 F2 D3 A1 20 4E 6F 72 6D 61 6C 0A 1B 21 10 B1
B6 B8 DF 48 1B 21 20 B1 B6 BF ED 57 1B 21 30 B1 B6 B8 DF BF ED 48 20 57 1B 21 00 D5 FD B3 A3 B4
F3 D0 A1 4E 0A 45 53 43 20 24 20 6E 4C 20 6E 48 20 C9 E8 D6 C3 BE F8 B6 D4 B4 F2 D3 A1 CE BB D6
C3 0A 1B 24 0C 00 47 50 52 4F 20 31 32 20 30 30 0A 1B 24 18 00 47 50 52 4F 20 32 34 20 30 30 0A
1B 21 20 B1 B6 BF ED B4 F2 D3 A1 20 57 69 64 74 68 0A 1B 24 30 00 47 50 52 4F 20 34 38 20 30 30
0A 1B 24 00 01 47 50 52 4F 20 30 30 20 30 31 0A 1B 24 18 01 47 50 52 4F 20 32 34 20 30 31 0A 1B
21 00 D5 FD B3 A3 B4 F2 D3 A1 20 4E 6F 72 6D 61 6C 0A 45 53 43 20 26 20 B6 A8 D2 E5 D7 D4 B6 A8
D2 E5 B7 C7 D6 D0 CE C4 D7 D6 B7 FB 0A 1B 26 03 59 59 0C 0F 03 00 30 80 00 40 40 20 80 40 10 80
40 10 80 20 10 80 20 10 40 20 20 30 10 00 0C 0F 00 00 00 00 00 00 00 1B 21 30 D1 A1 D4 F1 20 1B
25 01 59 C8 A1 CF FB 20 1B 25 00 59 1B 21 00 D1 A1 D4 F1 20 1B 25 01 59 C8 A1 CF FB 20 1B 25 00
59 0A 0A 45 53 43 20 2A 20 D1 A1 D4 F1 CE BB CD BC C4 A3 CA BD 0A 1B 61 01 1B 21 30 6D 3D 30 1B
2A 00 46 00 01 02 04 08 10 20 40 80 40 20 10 08 04 02 01 02 04 08 10 20 40 80 40 20 10 08 04 02
01 02 04 08 10 20 40 80 40 20 10 08 04 02 01 02 04 08 10 20 40 80 40 20 10 08 04 02 01 02 04 08
10 20 40 80 40 20 10 08 04 02 0A 1B 21 30 6D 3D 31 1B 2A 01 46 00 01 02 04 08 10 20 40 80 40 20
10 08 04 02 01 02 04 08 10 20 40 80 40 20 10 08 04 02 01 02 04 08 10 20 40 80 40 20 10 08 04 02
01 02 04 08 10 20 40 80 40 20 10 08 04 02 01 02 04 08 10 20 40 80 40 20 10 08 04 02 0A 6D 3D 33
32 1B 2A 20 14 00 FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
FF FF 0A 6D 3D 33 33 1B 2A 21 14 00 FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
FF FF FF FF FF FF FF FF 0A 0A 1B 40 45 53 43 20 2D 20 6E 20 C9 E8 D6 C3 2F C8 A1 CF FB CF C2 BB
AE CF DF C4 A3 CA BD 0A 1B 2D 00 6E 3D 30 0A 1B 2D 01 6E 3D 31 0A 1B 2D 02 6E 3D 32 0A 1B 2D 30
6E 3D 34 38 0A 1B 2D 31 6E 3D 34 39 0A 1B 2D 32 6E 3D 35 30 0A 1B 2D 00 45 53 43 20 33 20 6E 0A
C9 E8 D6 C3 D0 D0 BC E4 BE E0 44 65 66 61 75 6C 74 0A 1B 33 00 45 53 43 20 33 20 6E 0A C9 E8 D6
C3 D0 D0 BC E4 BE E0 20 6E 3D 30 0A 1B 33 3C 45 53 43 20 33 20 6E 0A C9 E8 D6 C3 D0 D0 BC E4 BE
E0 20 6E 3D 36 30 0A 1B 33 B4 45 53 43 20 33 20 6E 0A C9 E8 D6 C3 D0 D0 BC E4 BE E0 20 6E 3D 31
38 30 0A 1B 32 0A 45 53 43 20 32 0A C9 E8 D6 C3 D0 D0 BC E4 BE E0 44 65 66 61 75 6C 74 0A 45 53
43 20 45 20 6E 20 C9 E8 D6 C3 2F C8 A1 CF FB BC D3 B4 D6 C4 A3 CA BD 0A 1B 45 00 C9 E8 D6 C3 20
6E 3D 30 0A 1B 45 01 C9 E8 D6 C3 20 6E 3D 31 0A 1B 45 02 C9 E8 D6 C3 20 6E 3D 32 0A 1B 45 03 C9
E8 D6 C3 20 6E 3D 33 0A 45 53 43 20 47 20 6E 20 C9 E8 D6 C3 2F C8 A1 CF FB BC D3 B4 D6 C4 A3 CA
BD 0A 1B 47 00 C9 E8 D6 C3 20 6E 3D 30 0A 1B 47 01 C9 E8 D6 C3 20 6E 3D 31 0A 1B 47 02 C9 E8 D6
C3 20 6E 3D 32 0A 1B 47 03 C9 E8 D6 C3 20 6E 3D 33 0A 1B 47 04 C9 E8 D6 C3 20 6E 3D 34 0A 45 53
43 20 4A 20 6E 20 B4 F2 D3 A1 B2 A2 D7 DF D6 BD 6E A1 C1 30 2E 31 32 35 6D 6D 0A 1B 4A 00 6E 3D
30 1B 4A 1E 6E 3D 33 30 1B 4A 3C 6E 3D 36 30 1B 4A B4 6E 3D 31 38 30 0A 45 53 43 20 5C 20 6E 4C
20 6E 48 20 C9 E8 D6 C3 CF E0 B6 D4 B4 F2 D3 A1 CE BB D6 C3 0A BC D1 B2 A9 47 50 52 4F 1B 5C 00
00 30 30 30 30 0A BC D1 B2 A9 47 50 52 4F 1B 5C 0C 00 31 32 30 30 0A 1B 24 30 00 BC D1 B2 A9 47
50 52 4F 1B 5C 18 00 32 34 30 30 0A 1B 21 20 B1 B6 BF ED B4 F2 D3 A1 20 57 69 64 74 68 0A BC D1
B2 A9 47 50 52 4F 1B 5C 30 00 34 38 30 30 0A 1B 21 00 D5 FD B3 A3 B4 F2 D3 A1 20 4E 6F 72 6D 61
6C 0A BC D1 B2 A9 47 50 52 4F 1B 5C 00 01 30 30 30 31 0A BC D1 B2 A9 47 50 52 4F 1B 5C 18 01 32
34 30 31 0A 45 53 43 20 20 24 20 B6 A8 D2 E5 D3 C3 BB A7 D7 D4 B6 A8 D2 E5 D7 D6 B7 FB 0A 1B 26
03 59 59 0C 0F 03 00 30 80 00 40 40 20 80 40 10 80 40 10 80 20 10 80 20 10 40 20 20 30 10 00 0C
0F 00 00 00 00 00 00 00 1B 25 01 59 1B 25 00 57 65 6C 63 6F 6D 65 20 1B 25 00 59 1B 25 00 54 6F
20 47 61 69 6E 73 63 68 61 21 0A 1B 21 B8 1B 25 01 59 1B 25 00 57 65 6C 63 6F 6D 65 20 1B 25 00
1B 21 00 59 54 6F 20 47 61 69 6E 73 63 68 61 21 0A 45 53 43 20 61 20 6E 20 D1 A1 D4 F1 B6 D4 C6
EB B7 BD CA BD 0A 1B 61 00 45 53 43 61 20 30 0A 45 53 43 20 20 61 20 30 0A 45 53 43 20 20 20 61
20 30 0A 1B 61 01 45 53 43 61 20 31 0A 45 53 43 20 20 61 20 31 0A 45 53 43 20 20 20 61 20 31 0A
1B 61 02 45 53 43 61 20 32 0A 45 53 43 20 20 61 20 32 0A 45 53 43 20 20 20 61 20 32 0A 1B 61 30
45 53 43 61 20 34 38 0A 45 53 43 20 20 61 20 34 38 0A 45 53 43 20 20 20 61 20 34 38 0A 1B 61 31
45 53 43 61 20 34 39 0A 45 53 43 20 20 61 20 34 39 0A 45 53 43 20 20 20 61 20 34 39 0A 1B 61 32
45 53 43 61 20 35 30 0A 45 53 43 20 20 61 20 35 30 0A 45 53 43 20 20 20 61 20 35 30 0A 0A 1B 40
45 53 43 20 64 20 6E 20 B4 F2 D3 A1 B2 A2 D7 DF D6 BD 6E D0 D0 0A 6E 3D 30 1B 64 00 6E 3D 34 1B
64 04 6E 3D 38 1B 64 08 45 53 43 7B 6E 20 C9 E8 D6 C3 2F C8 A1 CF FB B5 B9 D6 C3 C4 A3 CA BD 0A
1B 7B 00 6E 3D 30 0A 1B 7B 01 6E 3D 31 0A 1B 7B 02 6E 3D 32 0A 1B 7B 03 6E 3D 33 0A 1B 7B 04 6E
3D 34 0A 1D 2A 08 03 FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF
00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF
FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00
FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF
00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF
FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00 FF FF 00
FF FF 00 FF FF 00 FF 1D 2F 00 47 50 52 4F 0A 1D 2F 01 47 50 52 4F 0A 1D 2F 02 47 50 52 4F 0A 1D
2F 03 47 50 52 4F 0A 1D 2F 30 47 50 52 4F 0A 1D 2F 31 47 50 52 4F 0A 1D 2F 32 47 50 52 4F 0A 1D
2F 33 47 50 52 4F 0A 1B 21 00 0A 0A 46 53 20 21 20 6E 20 C9 E8 D6 C3 BA BA D7 D6 B4 F2 D3 A1 B7
BD CA BD 0A 1C 21 04 B1 B6 BF ED 20 6E 3D 34 0A 1C 21 08 B1 B6 B8 DF 20 6E 3D 38 0A 1C 21 80 CF
C2 BB AE CF DF 20 6E 3D 31 32 38 0A 1C 21 8C B1 B6 BF ED B8 DF CF C2 BB AE CF DF 20 6E 3D 31 34
30 0A 1C 21 00 D5 FD B3 A3 20 6E 3D 30 0A 46 53 20 2D 20 6E 20 C9 E8 D6 C3 2F C8 A1 CF FB BA BA
D7 D6 CF C2 BB AE CF DF 0A 1C 2D 00 6E D6 B5 CE AA 30 0A 1C 2D 01 6E D6 B5 CE AA 31 0A 1C 2D 02
6E D6 B5 CE AA 32 0A 1C 2D 30 6E D6 B5 CE AA 34 38 0A 1C 2D 31 6E D6 B5 CE AA 34 39 0A 1C 2D 32
6E D6 B5 CE AA 35 30 0A 1C 2D 00 6E D6 B5 CE AA 30 0A 1C 2E 46 53 20 2E 20 43 61 6E 63 65 6C 20
48 61 6E 7A 69 20 CD CB B3 F6 BA BA D7 D6 B4 F2 D3 A1 B7 BD CA BD 0A 1C 26 46 53 20 26 20 53 65
6C 65 63 74 20 48 61 6E 7A 69 20 BD F8 C8 EB BA BA D7 D6 B4 F2 D3 A1 B7 BD CA BD 0A 46 53 20 32
20 63 31 20 63 32 20 64 31 2E 2E 2E 64 6B 20 D7 D4 B6 A8 D2 E5 BA BA D7 D6 0A 1C 32 FE A1 FF FF
FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
FF FF FF FF FF FF 1C 53 00 0C 1C 21 00 FE A1 1C 21 04 FE A1 1C 21 08 FE A1 1C 21 0C FE A1 0A 0A
1C 21 00 46 53 20 53 20 6E 31 20 6E 32 20 C9 E8 D6 C3 BA BA D7 D6 D7 F3 D3 D2 BC E4 BE E0 0A 1C
53 30 00 D7 F3 BC E4 BE E0 6E 31 3D 34 38 2C D3 D2 BC E4 BE E0 6E 32 3D 30 0A 1C 53 00 30 D7 F3
BC E4 BE E0 6E 31 3D 30 2C D3 D2 BC E4 BE E0 6E 32 3D 34 38 0A 1C 53 30 30 D7 F3 BC E4 BE E0 6E
31 3D 34 38 2C D3 D2 BC E4 BE E0 6E 32 3D 34 38 0A 1C 53 00 00 D7 F3 BC E4 BE E0 6E 31 3D 30 2C
D3 D2 BC E4 BE E0 6E 32 3D 30 0A 46 53 20 57 20 6E 20 C9 E8 D6 C3 BA BA D7 D6 34 B1 B6 B4 F2 D3
A1 0A 1C 57 00 C9 E8 D6 C3 6E 3D 30 0A 1C 57 01 C9 E8 D6 C3 6E 3D 31 0A 1C 57 02 C9 E8 D6 C3 6E
3D 32 0A 1C 57 03 C9 E8 D6 C3 6E 3D 33 0A 1C 57 04 C9 E8 D6 C3 6E 3D 34 0A B2 E2 CA D4 45 53 43
20 4D D1 A1 D4 F1 D7 D6 CC E5 C3 FC C1 EE 0A 1B 4D 00 D1 A1 D4 F1 D7 D6 CC E5 45 53 43 20 4D 20
6E 3D 30 0A 1B 4D 01 D1 A1 D4 F1 D7 D6 CC E5 45 53 43 20 4D 20 6E 3D 31 0A 1B 4D 30 D1 A1 D4 F1
D7 D6 CC E5 45 53 43 20 4D 20 6E 3D 34 38 0A 1B 4D 31 D1 A1 D4 F1 D7 D6 CC E5 45 53 43 20 4D 20
6E 3D 34 39 0A 1B 40 B3 F5 CA BC B2 E2 CA D4 45 53 43 20 4D D1 A1 D4 F1 D7 D6 CC E5 C3 FC C1 EE
0A 1B 40 47 53 20 21 20 6E 20 D1 A1 D4 F1 D7 D6 CC E5 B4 F3 D0 A1 0A 47 53 20 21 20 6E 20 D1 A1
D4 F1 D7 D6 CC E5 B4 F3 D0 A1 2D 2D B1 B6 B8 DF 48 65 69 67 68 74 0A 1D 21 00 C9 E8 D6 C3 6E 3D
30 0A 1D 21 01 C9 E8 D6 C3 6E 3D 31 0A 1D 21 02 C9 E8 D6 C3 6E 3D 32 0A 1D 21 03 C9 E8 D6 C3 6E
3D 33 0A 1D 21 04 C9 E8 D6 C3 6E 3D 34 0A 1D 21 05 C9 E8 D6 C3 6E 3D 35 0A 1D 21 06 C9 E8 D6 C3
6E 3D 36 0A 1D 21 07 C9 E8 D6 C3 6E 3D 37 0A 1D 21 00 47 53 20 21 20 6E 20 D1 A1 D4 F1 D7 D6 CC
E5 B4 F3 D0 A1 2D 2D B1 B6 BF ED 57 69 64 74 68 0A 1D 21 00 C9 E8 D6 C3 6E 3D 30 0A 1D 21 10 C9
E8 D6 C3 6E 3D 31 36 0A 1D 21 20 C9 E8 D6 C3 6E 3D 33 32 0A 1D 21 30 C9 E8 D6 C3 6E 3D 34 38 0A
1D 21 40 C9 E8 D6 C3 6E 3D 36 34 0A 1D 21 50 C9 E8 D6 C3 6E 3D 38 30 0A 1D 21 60 C9 E8 D6 C3 6E
3D 39 36 0A 1D 21 70 C9 E8 D6 C3 6E 3D 31 31 32 0A 1D 21 07 B8 DF 38 1D 21 70 BF ED 38 1D 21 43
A3 A8 B8 DF 34 BF ED 35 A3 A9 0A 1D 21 00 1B 56 01 D0 FD D7 AA 39 30 B6 C8 0A 1D 21 07 B8 DF 38
1D 21 70 BF ED 38 1D 21 43 A3 A8 B8 DF 34 BF ED 35 A3 A9 0A 1D 21 77 1B 56 00 C8 A1 CF FB D0 FD
D7 AA 39 30 B6 C8 0A 1D 21 00 47 4F BC D1 1D 21 11 47 BC D1 1D 21 77 47 BC D1 1D 21 00 1B 56 01
47 BC D1 0A 1B 40 1C 43 01 1D 21 00 47 50 52 4F BC D1 B2 A9 1D 21 11 47 50 52 4F BC D1 B2 A9 1D
21 22 47 50 52 4F BC D1 B2 A9 1D 21 33 47 50 52 4F BC D1 B2 A9 1D 21 44 47 50 52 4F BC D1 B2 A9
1D 21 55 47 50 52 4F BC D1 B2 A9 1D 21 66 47 50 52 4F BC D1 B2 A9 1D 21 77 47 50 52 4F BC D1 B2
A9 0A 1B 40 1D 21 33 1B 7B 01 31 20 47 BC D1 1B 21 80 1C 21 80 20 20 32 20 47 BC D1 0A 1B 40 1C
43 01 B2 E2 CA D4 47 53 A3 D0 B6 D4 47 53 20 4C D7 F3 B1 DF BE E0 47 53 20 57 B4 F2 D3 A1 BF ED
B6 C8 B5 C4 D3 B0 CF EC 0A 1D 50 B4 B4 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37 38
39 BC D1 B2 A9 0A 1D 4C 3C 00 1D 57 78 00 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35 36 37
38 39 BC D1 B2 A9 0A 1B 40 1C 43 01 1D 50 5A 5A 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34 35
36 37 38 39 BC D1 B2 A9 0A 1D 4C 3C 00 1D 57 78 00 30 31 32 33 34 35 36 37 38 39 30 31 32 33 34
35 36 37 38 39 BC D1 B2 A9 0A 1B 40 1C 43 01 1D 57 00 02 B2 E2 CA D4 47 53 20 50 B6 D4 45 53 43
20 53 50 C9 E8 D6 C3 D3 D2 BC E4 BE E0 B5 C4 D3 B0 CF EC 0A B2 E2 CA D4 47 53 0A 1D 50 00 00 1C
53 00 18 1B 20 18 D3 D2 BC E4 BE E0 32 34 78 3D 30 79 3D 30 0A BA BA 57 65 6C 63 6F 6D 65 0A 1D
50 5A 5A 1C 53 00 18 1B 20 18 D3 D2 BC E4 BE E0 32 34 78 3D 39 30 79 3D 39 30 0A BA BA 57 65 6C
63 6F 6D 65 0A 1D 50 B4 B4 1C 53 00 18 1B 20 18 D3 D2 BC E4 BE E0 32 34 78 3D 31 38 30 79 3D 31
38 30 0A BA BA 57 65 6C 63 6F 6D 65 0A 1D 50 0E 0E 1C 53 00 18 1B 20 18 D3 D2 BC E4 BE E0 32 34
78 3D 32 37 30 79 3D 32 37 30 0A BA BA 57 65 6C 63 6F 6D 65 0A 1D 50 68 68 1C 53 00 18 1B 20 18
D3 D2 BC E4 BE E0 32 34 78 3D 33 36 30 79 3D 33 36 30 0A BA BA 57 65 6C 63 6F 6D 65 0A 1B 40 1C
43 01 1D 57 00 02 1C 53 00 18 1B 20 18 B3 F5 CA BC D3 D2 BC E4 BE E0 BC D1 B2 A9 47 50 52 4F 0A
1B 40 1C 43 01 1D 57 00 02 B2 E2 CA D4 47 53 20 50 B6 D4 45 53 43 20 24 C9 E8 D6 C3 BE F8 B6 D4
B4 F2 D3 A1 CE BB D6 C3 B5 C4 D3 B0 CF EC 0A 1D 50 00 00 1B 24 18 00 BE F8 B6 D4 32 34 78 3D 30
79 3D 30 0A 1D 50 5A 5A 1B 24 18 00 BE F8 B6 D4 32 34 78 3D 39 30 79 3D 39 30 0A 1D 50 B4 B4 1B
24 18 00 BE F8 B6 D4 32 34 78 3D 31 38 30 79 3D 31 38 30 0A 1D 50 0E 0E 1B 24 18 00 BE F8 B6 D4
32 34 78 3D 32 37 30 79 3D 32 37 30 0A 1D 50 68 68 1B 24 18 00 BE F8 B6 D4 32 34 78 3D 33 36 30
79 3D 33 36 30 0A 1B 40 1C 43 01 1D 57 00 02 1B 24 18 00 B3 F5 CA BC BE F8 B6 D4 BC D1 B2 A9 47
50 52 4F 0A 1B 40 1C 43 01 1D 57 00 02 B2 E2 CA D4 CF E0 B6 D4 47 53 A3 D0 B6 D4 45 53 43 20 5C
C9 E8 D6 C3 CF E0 B6 D4 B4 F2 D3 A1 CE BB D6 C3 B5 C4 D3 B0 CF EC 0A 1D 50 00 00 BC D1 B2 A9 BB
F9 D7 BC 1B 5C 18 00 CF E0 B6 D4 32 34 78 3D 30 79 3D 30 0A 1D 50 5A 5A BC D1 B2 A9 BB F9 D7 BC
1B 5C 18 00 CF E0 B6 D4 32 34 78 3D 39 30 79 3D 39 30 0A 1D 50 B4 B4 BC D1 B2 A9 BB F9 D7 BC 1B
5C 18 00 CF E0 B6 D4 32 34 78 3D 31 38 30 79 3D 31 38 30 0A 1D 50 0E 0E BC D1 B2 A9 BB F9 D7 BC
1B 5C 18 00 CF E0 B6 D4 32 34 78 3D 32 37 30 79 3D 32 37 30 0A 1D 50 68 68 BC D1 B2 A9 BB F9 D7
BC 1B 5C 18 00 CF E0 B6 D4 32 34 78 3D 33 36 30 79 3D 33 36 30 0A 1B 40 1C 43 01 1D 57 00 02 BC
D1 B2 A9 BB F9 D7 BC 1B 5C 18 00 B3 F5 CA BC BC D1 B2 A9 47 50 52 4F 0A 1B 40 1C 43 01 1D 57 00
02 B2 E2 CA D4 47 53 A3 D0 B6 D4 47 53 20 4C C9 E8 D6 C3 D7 F3 B1 DF BE E0 B5 C4 D3 B0 CF EC 0A
1D 50 00 00 1D 4C 30 00 D7 F3 B1 DF BE E0 34 38 78 3D 30 79 3D 30 0A 1D 50 5A 5A 1D 4C 30 00 D7
F3 B1 DF BE E0 34 38 78 3D 39 30 79 3D 39 30 0A 1D 50 B4 B4 1D 4C 30 00 D7 F3 B1 DF BE E0 34 38
78 3D 31 38 30 79 3D 31 38 30 0A 1D 50 0E 0E 1D 4C 30 00 D7 F3 B1 DF BE E0 34 38 78 3D 32 37 30
79 3D 32 37 30 0A 1D 50 68 68 1D 4C 30 00 D7 F3 B1 DF BE E0 34 38 78 3D 33 36 30 79 3D 33 36 30
0A 1B 40 1C 43 01 1D 57 00 02 1D 4C 30 00 B3 F5 CA BC D7 F3 B1 DF BE E0 BC D1 B2 A9 47 50 52 4F
0A 1B 40 1C 43 01 B2 E2 CA D4 47 53 A3 D0 B6 D4 47 53 20 57 C9 E8 D6 C3 B4 F2 D3 A1 BF ED B6 C8
B5 C4 D3 B0 CF EC 0A 1D 50 00 00 1D 57 30 00 B4 F2 D3 A1 BF ED B6 C8 31 32 38 78 3D 30 79 3D 30
0A 1D 50 5A 5A 1D 57 30 00 B4 F2 D3 A1 BF ED B6 C8 31 32 38 78 3D 39 30 79 3D 39 30 0A 1D 50 B4
B4 1D 57 30 00 B4 F2 D3 A1 BF ED B6 C8 31 32 38 78 3D 31 38 30 79 3D 31 38 30 0A 1D 50 0E 0E 1D
57 30 00 B4 F2 D3 A1 BF ED B6 C8 31 32 38 78 3D 32 37 30 79 3D 32 37 30 0A 1D 50 68 68 1D 57 30
00 B4 F2 D3 A1 BF ED B6 C8 31 32 38 78 3D 33 36 30 79 3D 33 36 30 0A 1B 40 1C 43 01 1D 57 80 00
B3 F5 CA BC B4 F2 D3 A1 BF ED B6 C8 BC D1 B2 A9 47 50 52 4F 0A 1B 40 1C 43 01 1D 57 00 02 B2 E2
CA D4 CF E0 B6 D4 47 53 A3 D0 B6 D4 45 53 43 20 33 C9 E8 D6 C3 D0 D0 BC E4 BE E0 B5 C4 D3 B0 CF
EC 0A 1D 50 00 00 1B 33 18 D0 D0 BC E4 BE E0 32 34 0A 78 3D 30 79 3D 30 0A 1D 50 5A 5A 1B 33 18
D0 D0 BC E4 BE E0 32 34 0A 78 3D 39 30 79 3D 39 30 0A 1D 50 B4 B4 1B 33 18 D0 D0 BC E4 BE E0 32
34 0A 78 3D 31 38 30 79 3D 31 38 30 0A 1D 50 0E 0E 1B 33 18 D0 D0 BC E4 BE E0 32 34 0A 78 3D 32
37 30 79 3D 32 37 30 0A 1D 50 68 68 1B 33 18 D0 D0 BC E4 BE E0 32 34 0A 78 3D 33 36 30 79 3D 33
36 30 0A 1B 40 1C 43 01 1D 57 00 02 1B 33 18 B3 F5 CA BC D0 D0 BC E4 BE E0 BC D1 B2 A9 47 50 52
4F 0A BC D1 B2 A9 47 50 52 4F 0A 1B 40 1D 57 00 02 B2 E2 CA D4 CF E0 B6 D4 47 53 A3 D0 B6 D4 45
53 43 20 4A D7 DF D6 BD 6E B5 E3 D0 D0 D3 B0 CF EC 0A 1D 50 00 00 D7 DF D6 BD 34 38 0A 1B 4A 30
78 3D 30 79 3D 30 0A 1D 50 5A 5A D7 DF D6 BD 34 38 0A 1B 4A 30 78 3D 39 30 79 3D 39 30 0A 1D 50
B4 B4 D7 DF D6 BD 34 38 0A 1B 4A 30 78 3D 31 38 30 79 3D 31 38 30 0A 1D 50 0E 0E D7 DF D6 BD 34
38 0A 1B 4A 30 78 3D 32 37 30 79 3D 32 37 30 0A 1D 50 68 68 D7 DF D6 BD 34 38 0A 1B 4A 30 78 3D
33 36 30 79 3D 33 36 30 0A 1B 40 1D 57 00 02 B3 F5 CA BC D7 DF D6 BD BC D1 B2 A9 47 50 52 4F 0A
1B 4A 30 BC D1 B2 A9 47 50 52 4F 0A 1B 40 1B 2E 02 0A 1D 56 42 00
```

### CMD_TEST_PAGEMODE

4143 bytes · `resources/payloads/CMD_TEST_PAGEMODE.bin` · `resources/payloads/CMD_TEST_PAGEMODE.hex` · SHA-256 `f9f73a216e28af29a57c6b40187b143d6455e62e2aaf484daba3229cc45a6099`

```text
31 29 20 50 61 67 65 20 4D 6F 64 65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20
3A 20 31 30 20 79 20 3A 20 31 30 0A 09 77 69 64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74
20 3A 20 33 30 30 0A 1B 4C 1B 57 0A 00 0A 00 20 01 2C 01 0C 32 29 20 50 61 67 65 20 4D 6F 64 65
20 53 65 74 20 41 72 65 61 0A 28 20 45 53 43 20 57 20 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30
30 0A 09 77 69 64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20 54 65
78 74 20 54 20 35 4C 49 4E 45 2C 20 46 46 0A 1B 4C 1B 57 00 00 00 00 20 01 2C 01 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 0C 33 29 20 50 61 67 65 20 4D 6F 64 65
20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 29 20 78 20 3A 20 35 30 20 79 20 3A 20 35 30 0A 09
77 69 64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20 54 65 78 74 20
54 20 35 4C 49 4E 45 2C 20 46 46 0A 1B 4C 1B 57 32 00 32 00 20 01 2C 01 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 0C 34 29 20 50 61 67 65 20 4D 6F 64 65 20 53 65
74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20 35 30 20 79 20 3A 20 35 30 0A 09 77 69
64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74 20 3A 20 36 30 30 2C 20 54 65 78 74 20 54 20
31 30 4C 69 6E 65 0A 28 45 53 43 20 57 29 20 78 20 3A 20 35 30 20 79 20 3A 20 35 30 0A 09 77 69
64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20 54 65 78 74 20 41 20
35 4C 69 6E 65 2C 20 46 46 0A 1B 4C 1B 57 32 00 32 00 20 01 58 02 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 1B 57 32 00 32 00 20 01 2C 01 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 0C 35 29 20 50 61 67 65 20 4D 6F 64 65 20 53 65 74 20 41 72 65 61 0A 28
45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 35 31
32 2C 20 68 65 69 67 68 74 20 3A 20 36 30 30 2C 20 54 65 78 74 20 54 20 31 4C 69 6E 65 0A 28 45
53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 32 35 36
2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20 54 65 78 74 20 41 20 32 4C 69 6E 65 2C 20 46 46
0A 1B 4C 1B 57 00 00 00 00 40 02 58 02 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 1B 57 00
00 00 00 20 01 2C 01 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 0C 36 29 20 50 61 67 65 20
4D 6F 64 65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A
20 32 35 36 0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C
20 54 65 78 74 20 54 20 32 4C 69 6E 65 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A
20 30 30 0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 36 30 2C 20 54
65 78 74 20 41 20 31 4C 69 6E 65 2C 20 46 46 0A 1B 4C 1B 57 00 00 00 01 40 02 2C 01 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 1B 57 00 00
00 00 40 02 3C 00 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 0C 37 29 20 50 61 67 65 20 4D
6F 64 65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20
32 35 36 0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20
4C 69 6E 65 20 66 65 65 64 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A
09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 36 30 2C 20 54 65 78 74 20
41 20 31 4C 69 6E 65 2C 20 46 46 0A 1B 4C 1B 57 00 00 00 01 40 02 2C 01 0A 1B 57 00 00 00 00 40
02 3C 00 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 0C 38 29 20 50 61 67 65 20 4D 6F 64 65
20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 36 30 30
0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20 4C 69 6E
65 20 66 65 65 64 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 33 30 30 0A 09 77
69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20 4C 69 6E 65 20 66
65 65 64 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68
20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 54 65 78 74 20 41 20 31 4C 69 6E
65 2C 20 46 46 0A 1B 4C 1B 57 00 00 58 02 40 02 2C 01 0A 1B 57 00 00 2C 01 40 02 2C 01 0A 1B 57
00 00 00 00 40 02 2C 01 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 0C 39 29 20 50 61 67 65
20 4D 6F 64 65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20
3A 20 31 35 30 0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 31 35 30
2C 20 54 65 78 74 20 54 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A 09
77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 31 35 30 2C 20 54 65 78 74 20
41 20 33 4C 69 6E 65 2C 20 46 46 0A 1B 4C 1B 57 00 00 96 00 40 02 96 00 54 1B 57 00 00 00 00 40
02 96 00 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 0C 31 30 29 20 50 61 67 65 20 4D 6F 64
65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30
0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 31 35 30 2C 20 54 65 78
74 20 54 20 32 6C 69 6E 65 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A
09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65 69 67 68 74 20 3A 20 33 30 30 2C 20 54 65 78 74
20 41 20 34 4C 69 6E 65 2C 20 46 46 0A 1B 4C 1B 57 00 00 00 00 40 02 96 00 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 1B 57 00 00 00 00 40
02 2C 01 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 0C 31 31 29 20 50 61 67 65 20 4D 6F 64 65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20
57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 32 35 36 2C 20 68
65 69 67 68 74 20 3A 20 33 30 30 2C 20 54 65 78 74 20 54 20 35 4C 69 6E 65 0A 28 45 53 43 20 57
29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C 20 68 65
69 67 68 74 20 3A 20 33 30 30 2C 20 54 65 78 74 20 41 20 35 4C 69 6E 65 2C 20 46 46 0A 1B 4C 1B
57 00 00 00 00 20 01 2C 01 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 1B 57 00 00 00 00 40 02 2C 01 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 0C 31 32 29 20
50 61 67 65 20 4D 6F 64 65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20 32
35 36 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74 20 3A
20 33 30 30 2C 20 54 65 78 74 20 54 20 35 4C 69 6E 65 0A 28 45 53 43 20 57 29 20 78 20 3A 20 30
30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74 20 3A 20
33 30 30 2C 20 54 65 78 74 20 41 20 35 4C 69 6E 65 2C 20 46 46 0A 1B 4C 1B 57 20 01 00 00 20 01
2C 01 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54
54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 54 1B 57 00 00 00 00
20 01 2C 01 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 0C 31 33 29
20 50 61 67 65 20 4D 6F 64 65 20 53 65 74 20 41 72 65 61 0A 28 45 53 43 20 57 29 20 78 20 3A 20
30 30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 32 35 36 2C 20 68 65 69 67 68 74 20 3A
20 33 30 30 0A 41 62 20 70 6F 73 20 34 30 30 20 54 65 78 74 20 54 20 31 4C 69 6E 65 0A 28 45 53
43 20 57 29 20 78 20 3A 20 30 30 20 79 20 3A 20 30 30 0A 09 77 69 64 74 68 20 3A 20 35 31 32 2C
20 68 65 69 67 68 74 20 3A 20 36 30 30 2C 20 54 65 78 74 20 41 20 31 4C 69 6E 65 2C 20 46 46 0A
1B 4C 1B 57 00 00 00 00 40 02 2C 01 1D 24 00 01 1B 57 00 00 00 00 40 02 58 02 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41
41 41 41 41 41 41 41 41 41 41 0C 1D 56 41 00
```

## Offline verification examples

[Machine-readable fixtures](resources/examples.json) include all 28 read packets in execution order, all 256 possible code-page reply values mapped to picker indices (null means no match), writes and test-job lengths and digests for the 71 parseable entries, and sample dynamic packets. The following are synthetic decoder inputs using zeros for unknown bytes. They demonstrate the parsers only. No response prefix or key location in these examples is asserted as a device requirement.

|Source|Input bytes|Expected UI result|
|---|---|---|
|M.setPrinterStatus|00 00 00 00 00 00 00 00 3C 5D C0 00 2A|Head Open；Paper Out； with 24 V and 42 degree|
|M.setPrinterInfotoUI|00 00 00 00 00 00 00 00 00 00 03 E8 00 00 00 C8 00 00 00 03 00 04 00 05 00 00 00 00 00 00|1000 feed lines, 200 printed lines, 3 cuts, 4 head openings, 5 paper outs|
|M.setParaColumn|00 00 00 00 00 31 31 00 00 FA|250 mm/s at index 1|
|M.setParaColumn|00 00 00 00 00 31 32 00 01 03 07|On, count 3, duration 7. A subsequent write ends 01 07 03.|

Encoder checks from M.AllFunctionCollection and BitmapTool.bitmapToHexString include the code-page 0 job (390 bytes, SHA-256 `82b078f28ea7b8992a1a1d9ea4eb29758786fb80f1ba2794ba1fcdfdb70fb5f1`) and the 1×3 logo in the NV section. For a second packing check, a 2×9 logo with black pixels only at zero-based (0,0), (0,8), (1,7) gives dimensions 01 00 02 00, then 80 01 01 00 and twelve zero bytes. The entire one-logo packet is 23 bytes.

## Limits of the evidence

- Host behavior is statically recovered. No live capture, Windows execution, device, descriptor dump or firmware sample was used. USB endpoint addresses, report lengths on actual hardware, bootloader entry sequence, required device firmware versions, network DHCP mode semantics, device-side storage, reboot timing, beeper duration units and NV memory capacity remain unverified.
- Only the response bytes inspected by the program are known. No invariant filler, checksum, ACK, interpretation of unused statistics bytes or response for unused SW_DATE can be inferred safely. Timing issues, WPF fallback details, ANSI code page, image decoding of transparency/color profiles, thread scheduling and actual driver behavior depend on environment. Exact on-device printed output is unknown.
- No handler exists for black-mark actions. No evidence of a separate factory reset, Bluetooth write, character glyph loader, UDP protocol, updater validation phase or status-based firmware lock check. Do not invent packets from labels. The Windows-specific defects above are documented for parity, not required for a reliable native implementation.

## Coverage and reproduction

The checklist contains **172 rows**, including hidden controls, automatic tasks, separate conditional writes and dormant paths. It includes all 92 buttons, six of which lack handlers. An option list has one operation unless independently actionable choices use different payloads. There are separate verification rows for each conditional read and write in a batch. Checklist JSON (`resources/checklist.json`) mirrors the table.

- Static audit (`tools/audit.py`) compares all three G80 archive members and the nested MSI to the working inputs, decodes MSI File rows and checks both cabinet files by exact equality. All 71 TypeDefs and 471 MethodDefs match the IL (`decompiled/assembly.il`) names and multiplicities. Each of the 39 namespaced types has C# source. IL also preserves the module, private implementation details, nested types, delegates, generated closures and WPF connectors. The project is an inspection aid. It was never built or run.
- Both embedded resource streams match the PE. The properties stream has no entries. The WPF stream has seven matching image/icon assets and eight BAML files with parsed XAML counterparts (startup, three windows, theme and three languages). The dictionaries contain 248, 258 and 258 entries respectively, 259 distinct keys. Key and value text was checked against the BAML. All 242 named XAML elements match IL connector field assignments. The register contains 329 rows, including unnamed controls and named layout elements. Its combo lists include all 91 static items, plus runtime sources.
- Extraction checks (`tools/prep.py`) compare the XAML subscriptions against IL function pointers. Generation (`tools/finish.py`) checks that every event-bearing control, all 109 event bindings, 96 distinct handlers and all 59 dispatch cases appear in the checklist mapping. The view model binds two device lists and has no separate command objects. The one unbound maintenance handler is explicitly listed. All 117 command strings are accounted for, with four unused constants identified above. All eight literal jobs/fragments match their named assignments in IL and PE static data. The remaining two byte initializers are the three feeds in send3empty and the partially overwritten erase template in erasure_section. The audit also compares each window, control, event and handler tuple with IL and checks all three transport switches. Parameter and form generation (`tools/build.py`) checks the batch order and counts, 28 read keys and lengths, 36 saved fields and enumerated option counts.
- To repeat against the supplied files from this directory, use `python3 -I -B tools/finish.py`. The audit uses the original attachment path, the existing local metadata libraries, extracted inputs, IL and decompiled files. It writes this document and companion data locally. No printer or Windows runtime is needed.

## Function checklist

Each testable action, independent option-driven operation and dormant action has an ID. The parameter table expands each read and write by field. Pure value entry and inclusion choices are specified in the register. X numbers refer to main XAML except named dialogs. H and P are defined at the top. The source column names the bound handler or supporting method, followed by any dispatch case. Hidden includes children of collapsed views. Dormant means no reachable UI action. Summaries omit ordinary connection probes. Local means no printer bytes.

| ID | Function | UI location | Command summary (hex) | Source / dispatch |
| --- | --- | --- | --- | --- |
| G001 | Initialize window and restore last IP | Main X2–76 | Local · HKLM IP | App.Main / G80MainWindow / UIInitial / LoadLastIP |
| G002 | Refresh devices on USB changes | Communication X13,26 | Local · WM_DEVICECHANGE | WindowThd_ContentRendered / UsbNotificationHandler |
| G003 | Choose RS232 and rescan | Communication interface X10 | Local | ConnectType_SelectionChanged |
| G004 | Select serial device | Communication interface X13 | Local | RS232_SelectedChnaged |
| G005 | Set host baud and close COM | Communication interface X14 | Local | BaudRateCom_SelectionChanged |
| G006 | Choose USB and rescan | Communication interface X23 | Local | ConnectType_SelectionChanged |
| G007 | Choose USB printer path | Communication interface X26 | Local | DeviceSelectUSB_SelectionChanged |
| G008 | Choose Ethernet and rescan | Communication interface X30 | Local | ConnectType_SelectionChanged |
| G009 | Enter TCP target | Communication X33 | Local · validated on use | chekckEthernetIPText |
| G010 | Test RS232 if X36 checked | Communication interface X39 | 1F 1B 10 01 00 → 8 | ConnectTest_Click |
| G011 | Test USB if X37 checked | Communication interface X39 | 1F 1B 10 02 00 → 8 | ConnectTest_Click |
| G012 | Test Ethernet if X38 checked | Communication interface X39 | 1F 1B 10 03 00 → 8 | ConnectTest_Click |
| G013 | Feed and cut on selected target | Communication interface X39 | 0A 0A 0A then 1D 56 42 00 | ConnectTest_Click / send3empty |
| G014 | Check communication before command | Ordinary actions · exceptions above | 1F 1B 10 04 00 → 9 | DifferInterfaceConnectChkAndSend / check*Communitcation |
| G015 | Read SN, model, version and date | Printer Information X51 | H 12 01 01 → 70 | ReadSNBtn_Click → RoadPrinterSN |
| G016 | Write serial number | Printer Information X52 | H 12 01 02 + 32 ACP bytes | SetSNBtn_Click → SetPrinterSN |
| G017 | Select English | Others X60 | Local | Language_SelectionChanged |
| G018 | Chinese UI dictionaries | Dormant · X60, App.xaml | Local · zh-TW fallback, zh-CN packaged | App.InitializeComponent / LoadLanguage |
| G019 | Import SettingPara.sp | Hidden · Others X65 | Local | LoadParaSettingFIleBtn_Click |
| G020 | Restart Printer | Others X66 | H 11 00 00 | Restart_Click → Restart |
| G021 | Save SettingPara.sp | Hidden · Others X69 | Local | WriteParaSettingFIleBtn_Click |
| G022 | Administrator login | Hidden · Others X70 | Local | AdminLoginBtn_Click |
| G023 | Submit password | Hidden · Login Dialog.xaml L11 | Local | OKButton_Click |
| G024 | Cancel login | Hidden · Login Dialog.xaml L12 | Local | CancelButton_Click |
| G025 | Idle logout and control lock | Hidden · administrator session | Local | IdleAndLogoutTimerStart / idle_timer_tick |
| G026 | SN password prompt | Dormant · no binding | Local · unused EnterSnPwd and EDIT_SN_PWD | Config / editSNAuthority |
| G027 | Send editor contents | Data Transfer X86 | GB18030, Big5 or raw hex | SendCmdBtn_Click → SendCmd |
| G028 | Print one LF | Data Transfer X87 | 0A | SendEnterBtn_Click → SendEmpty |
| G029 | Clear editor | Data Transfer X88 | Local | ClearCmdBtn_Click |
| G030 | Read text file | Data Transfer X89 | Local | OepnFileBtn_Click |
| G031 | Convert text to hex and back | Data Transfer X92 | Local | HexModeCheckbox_Checked, HexModeCheckbox_Unchecked |
| G032 | Validate timer interval | Data Transfer X96 | Local | NumberValidationTextBox |
| G033 | Start periodic send | Data Transfer X98 | Editor bytes per tick · TCP requests 9 | SendCmdItervalBtn_Click |
| G034 | Stop periodic send and close target | Data Transfer X98 | Local | SendCmdItervalBtn_Click |
| G035 | Select all parameter rows | Parameter Setting / Operations For All Parameters X115 | Local | SelectBtn_Click |
| G036 | Clear parameter selection | Parameter Setting / Operations For All Parameters X116 | Local | ClearAllBtn_Click |
| G037 | Load selected parameters | Parameter Setting / Operations For All Parameters X117 | H key 01 in table order | ReadAllBtn_Click → readALL |
| G038 | Write selected parameters | Parameter Setting / Operations For All Parameters X118 | Selected setters in table order | WriteAllBtn_Click → sendALL |
| G039 | Load IP address | Parameter Setting X117 · SetIPCheckbox | H 30 10 01 → 12 | readALL / setParaColumn |
| G040 | Load gateway | Parameter Setting X117 · SetGatewayCheckbox | H 30 11 01 → 12 | readALL / setParaColumn |
| G041 | Load MAC address | Parameter Setting X117 · SetMACCheckbox | H 30 12 01 → 14 | readALL / setParaColumn |
| G042 | Load disconnect time | Parameter Setting X117 · AutoDisconnectheckbox | H 30 13 01 → 9 | readALL / setParaColumn |
| G043 | Load client limit | Parameter Setting X117 · ConnectClientbox | H 30 14 01 → 9 | readALL / setParaColumn |
| G044 | Load network speed | Parameter Setting X117 · EthernetSpeedCheckbox | H 30 15 01 → 9 | readALL / setParaColumn |
| G045 | Load DHCP mode | Parameter Setting X117 · DHCPModeCheckbox | H 30 16 01 → 9 | readALL / setParaColumn |
| G046 | Load USB mode | Parameter Setting X117 · USBModeCheckbox | H 30 17 01 → 9 | readALL / setParaColumn |
| G047 | Load USB port policy | Parameter Setting X117 · USBFixedCheckbox | H 30 18 01 → 9 | readALL / setParaColumn |
| G048 | Load code page | Parameter Setting X117 · CodePageSetCheckbox | H 31 36 01 → 9 | readALL / setParaColumn |
| G049 | Load printer language | Parameter Setting X117 · LanguageSetCheckbox | H 31 28 01 → 9 | readALL / setParaColumn |
| G050 | Load Font B support | Parameter Setting X117 · FontBSettingCheckbox | H 31 23 01 → 9 | readALL / setParaColumn |
| G051 | Load custom font switch | Parameter Setting X117 · CustomziedFontCheckbox | H 31 29 01 → 9 | readALL / setParaColumn |
| G052 | Load feed direction | Parameter Setting X117 · DirectionCheckbox | H 31 13 01 → 9 | readALL / setParaColumn |
| G053 | Load motor speed switch | Parameter Setting X117 · MotorAccControlCheckbox | H 31 14 01 → 9 | readALL / setParaColumn |
| G054 | Load motor acceleration | Parameter Setting X117 · AccMotorCheckbox | H 31 15 01 → 9 | readALL / setParaColumn |
| G055 | Load print speed | Parameter Setting X117 · PrintSpeedCheckbox | H 31 31 01 → 10 | readALL / setParaColumn |
| G056 | Load density | Parameter Setting X117 · DensityCheckbox | H 31 27 01 → 9 | readALL / setParaColumn |
| G057 | Load paper-out reprint | Parameter Setting X117 · PaperOutReprintCheckbox | H 31 21 01 → 9 | readALL / setParaColumn |
| G058 | Load paper width | Parameter Setting X117 · PaperWidthCheckbox | H 31 30 01 → 9 | readALL / setParaColumn |
| G059 | Load head-close cut | Parameter Setting X117 · HeadCloseCutCheckbox | H 31 17 01 → 9 | readALL / setParaColumn |
| G060 | Load vertical offset | Parameter Setting X117 · YOffsetCheckbox | H 31 18 01 → 9 | readALL / setParaColumn |
| G061 | Load MAC display format | Parameter Setting X117 · MACShowCheckbox | H 31 24 01 → 9 | readALL / setParaColumn |
| G062 | Load QR support | Parameter Setting X117 · QRCodeCheckbox | H 31 25 01 → 9 | readALL / setParaColumn |
| G063 | Load test-page logo switch | Parameter Setting X117 · LogoPrintControlCheckbox | H 31 20 01 → 9 | readALL / setParaColumn |
| G064 | Load DIP mode | Parameter Setting X117 · DIPSwitchCheckbox | H 31 34 01 → 9 | readALL / setParaColumn |
| G065 | Load software DIP values | Parameter Setting X117 · DIPSwitchCom = 0 | H 31 35 01 → 9 | readALL / setParaColumn |
| G066 | Load cut beeper | Parameter Setting X117 · CutBeepSettingCheck | H 31 32 01 → 11 | readALL / setParaColumn |
| G067 | Set IP | Parameter Setting / Communication Parameter Setting X162 | P 91 00 49 50 + IPv4 | SetIPBtn_Click → SetIP |
| G068 | Set Gateway | Parameter Setting / Communication Parameter Setting X167 | H 30 11 02 + IPv4 | SetGatewayBtn_Click → SetGateway |
| G069 | Set Mac Addr. | Parameter Setting / Communication Parameter Setting X172 | P 91 00 49 44 00 47 50 r1 r2 r3 | SetMACBtn_Click → SetMAC |
| G070 | Disconnect time | Parameter Setting / Communication Parameter Setting X188 | P 95 01 02 03 11 12 13 (55 00 / 33 01 / 33 02 / 33 03 / 33 04 / 33 05 / 33 06 / 33 07 / 33 08 / 33 09) | AutoDisconnectBtn_Click → AutoDisconnect |
| G071 | Connections | Parameter Setting / Communication Parameter Setting X196 | P 99 01 02 03 11 12 13 (55 / 33) | ConnectClientBtn_Click → ConnectClient |
| G072 | Net Speed | Parameter Setting / Communication Parameter Setting X204 | P 9D 11 12 13 01 02 03 (33 / 55) | EthernetSpeedBtn_Click → EthernetSpeed |
| G073 | DHCP | Parameter Setting / Communication Parameter Setting X214 | P 10 13 14 15 19 18 17 (11 / 22 / 33 / 44) | DHCPModeBtn_Click → DHCPMode |
| G074 | USB Mode | Parameter Setting / Communication Parameter Setting X222 | P A3 16 17 18 19 18 17 (67 / 76) | USBModeBtn_Click → USBMode |
| G075 | USB Port | Parameter Setting / Communication Parameter Setting X230 | P 9C 11 12 13 01 02 03 (55 / 33) | USBFixedBtn_Click → USBFixed |
| G076 | Enable Beep | Parameter Setting / Printer Property Settings / Set Cut to Beep X291 | H 31 32 02 [enable] duration count | EnableCutBeepBtn_Click → CutBeepSettings |
| G077 | Duration | Parameter Setting / Printer Property Settings / Set Cut to Beep X304 | H 31 32 02 [enable] duration count | CutBeepDurationgBtn_Click → CutBeepSettings |
| G078 | Beep Times | Parameter Setting / Printer Property Settings / Set Cut to Beep X317 | H 31 32 02 [enable] duration count | CutBeepTimesBtn_Click → CutBeepSettings |
| G079 | SetCodePage | Parameter Setting / Printer Property Settings / Code Page X324 | P FF id | CodePageSetBtn_Click → CodePageSet |
| G080 | Print Code Page | Parameter Setting / Printer Property Settings / Code Page X325 | 1B 40 1C 2E 1B 33 6B 1B 74 id + grids | CodePagePrintBtn_Click → CodePagePrint |
| G081 | Set Language | Parameter Setting / Printer Property Settings X339 | P EE 11 12 13 55 0A / P EE 11 12 13 33 0A / P EE 11 12 13 66 0A / P EE 11 12 13 44 0A / P 9E 11 12 13 01 02 03 55 / P 9E 11 12 13 01 02 03 33 | LanguageSetBtn_Click → LanguageSet |
| G082 | FontB | Parameter Setting / Printer Property Settings X347 | P E5 09 06 03 (77 / AA) | FontBSettingBtn_Click → FontBSetting |
| G083 | Customize Font | Parameter Setting / Printer Property Settings X355 | H 31 29 02 (00 / 01) | CustomziedFontBtn_Click → CustomziedFont |
| G084 | Feed Direction | Parameter Setting / Printer Property Settings X363 | P 92 10 11 12 15 16 17 (33 / 55) | Direction_Click → SetDirection |
| G085 | Motor Speed | Parameter Setting / Printer Property Settings X371 | H 31 14 02 (00 / 01) | MotorAccControlBtn_Click → MotorAccControl |
| G086 | Motor Acce. | Parameter Setting / Printer Property Settings X382 | P 16 19 16 18 15 17 14 (01 / 02 / 03 / 04 / 05) | AccMotorBtn_Click → AccMotor |
| G087 | Speed | Parameter Setting / Printer Property Settings X391 | P 96 01 02 03 11 12 13 (66 / 55 / 33) | PrintSpeedBtn_Click → PrintSpeed |
| G088 | Density | Parameter Setting / Printer Property Settings X398 | P A9 06 05 04 03 02 01 (16 / 61 / 01 / 02 / 03 / 04 / 05 / 06 / 07 / 08) | DensityBtn_Click → Density |
| G089 | Reprint PaperOut | Parameter Setting / Printer Property Settings X406 | P F4 11 22 33 (33 / 55) | PaperOutReprintBtn_Click → PaperOutReprint |
| G090 | Paper Width | Parameter Setting / Printer Property Settings X414 | P A4 01 02 03 11 12 13 (33 / 55) | PaperWidthBtn_Click → PaperWidth |
| G091 | Vertical Offset | Parameter Setting / Printer Property Settings X422 | H 31 18 02 (00 / 01) | YOffsetBtn_Click → YOffset |
| G092 | Mac Display | Parameter Setting / Printer Property Settings X430 | P A5 04 05 06 09 08 07 (23 / 22) | MACShowBtn_Click → MACShow |
| G093 | QRCode | Parameter Setting / Printer Property Settings X438 | P 94 01 02 03 11 12 13 (55 / 33) | QRCodeBtn_Click → QRCode |
| G094 | PrintTest With Logo | Parameter Setting / Printer Property Settings X446 | H 31 20 02 (00 / 01) | LogoPrintControlBtn_Click → LogoPrintControl |
| G095 | DIP Switch | Parameter Setting / Printer Property Settings X456 | P C0 15 14 13 12 11 10 (77 / AA) | DIPSwitchBtn_Click → DIPSwitch |
| G096 | DIP · Cutter | Parameter Setting / Printer Property Settings / Software DIP Setting X462 | Local · inverted bit 0 on Set DIP | CheckBoxChanged |
| G097 | DIP · Beeper | Parameter Setting / Printer Property Settings / Software DIP Setting X466 | Local · inverted bit 1 on Set DIP | CheckBoxChanged |
| G098 | DIP · Density | Parameter Setting / Printer Property Settings / Software DIP Setting X470 | Local · inverted bit 2 on Set DIP | CheckBoxChanged |
| G099 | DIP · Chinese Prohibited | Parameter Setting / Printer Property Settings / Software DIP Setting X474 | Local · inverted bit 3 on Set DIP | CheckBoxChanged |
| G100 | DIP · 48/42 Characters | Parameter Setting / Printer Property Settings / Software DIP Setting X478 | Local · inverted bit 4 on Set DIP | CheckBoxChanged |
| G101 | DIP · Drawer | Parameter Setting / Printer Property Settings / Software DIP Setting X482 | Local · inverted bit 5 on Set DIP | CheckBoxChanged |
| G102 | DIP baud selection | Software DIP X486 | Local · C0/80/40/00 on Set DIP | DIPSetting |
| G103 | Set DIP | Parameter Setting / Printer Property Settings / Software DIP Setting X492 | P A1 10 11 12 13 14 15 bits | DIPSettingBtn_Click → DIPSetting |
| G104 | HeadClose Cut | Parameter Setting / Printer Property Settings X500 | H 31 17 02 (00 / 01) | HeadCloseCutBtn_Click → HeadCloseCut |
| G105 | Append, convert and preview images | NV Logo X514 | Local | OpenImgFileBtn_Click |
| G106 | Clear gallery | NV Logo X517 | Local | CleanGalleryBtn_Click |
| G107 | Download Logo | NV Logo X526 | 1C 71 n + image records | DonwaldLogoBtn_Click → DonwaldLogo |
| G108 | Clear Logo | NV Logo X527 | 1C 71 01 01 00 01 00 00 00 00 00 00 00 00 01 | ClearLogoBtn_Click → ClearLogo |
| G109 | Select logo magnification | NV Logo X531–534 | Local · m = 00/01/02/03 | nvLogoRadioBtnChecked |
| G110 | Print Logo | NV Logo / NV Logo Parameter Setting X540 | 1C 70 n m | PrintLogoBtn_Click → PrintLogo |
| G111 | BLine Bill Max Length | Hidden · BLine Settings X558 | None · unimplemented | unbound |
| G112 | After BLine Detected Test Feed | Hidden · BLine Settings X561 | None · unimplemented | unbound |
| G113 | BLine Max Width | Hidden · BLine Settings X564 | None · unimplemented | unbound |
| G114 | After BLine Detected Test Cut | Hidden · BLine Settings X567 | None · unimplemented | unbound |
| G115 | BLine Detected Feed | Hidden · BLine Settings X570 | None · unimplemented | unbound |
| G116 | BLine Detected Feed and Cut | Hidden · BLine Settings X575 | None · unimplemented | unbound |
| G117 | Load black mark settings | Dormant · BLine X545 | None · only a resource key | LoadBLineSettings in language XAML |
| G118 | Auto-refresh statistics and status | Dormant · X584 unbound | 1F 1B 41 31 01 then live and detail | MaintainTab_MouseLeftButtonDown |
| G119 | Load counters | Printer Statistics / counters X631 | 1F 1B 41 31 01 → 30 | PrinterInfoReadBtn_Click → PrinterInfoRead |
| G120 | Select all counters | Printer Statistics / counters X633 | Local | SelectAllBtn_Click |
| G121 | Clear feed lines if X605 checked | Printer Statistics / counters X634 | H 41 11 02 then reload | CLeanPrinterInfoBtn_Click → cleanPrinterInfo, CleanPrinterInfoOneByOne, PrinterInfoRead |
| G122 | Clear printed lines if X611 checked | Printer Statistics / counters X634 | H 41 12 02 then reload | CLeanPrinterInfoBtn_Click → cleanPrinterInfo, CleanPrinterInfoOneByOne, PrinterInfoRead |
| G123 | Clear cuts if X617 checked | Printer Statistics / counters X634 | H 41 13 02 then reload | CLeanPrinterInfoBtn_Click → cleanPrinterInfo, CleanPrinterInfoOneByOne, PrinterInfoRead |
| G124 | Clear head openings if X623 checked | Printer Statistics / counters X634 | H 41 14 02 then reload | CLeanPrinterInfoBtn_Click → cleanPrinterInfo, CleanPrinterInfoOneByOne, PrinterInfoRead |
| G125 | Clear paper outs if X629 checked | Printer Statistics / counters X634 | H 41 15 02 then reload | CLeanPrinterInfoBtn_Click → cleanPrinterInfo, CleanPrinterInfoOneByOne, PrinterInfoRead |
| G126 | Clear error count | Dormant · no checkbox | H 41 16 02 | AllFunctionCollection / iErrorTimesChecked |
| G127 | Clear all counters at once | Hidden · X753, unreachable via X634 alone | H 41 30 02 | cleanPrinterInfo / IsPrinterInfoAllChecked |
| G128 | Read status, voltage and temperature | Printer Statistics / Printer Status Information X652 | 1F 1B 10 04 00 → 9 then 1F 1B 42 01 01 → 13 | PrinterStatusQueryBtn_Click → queryPrinterStatus |
| G129 | Test Page(Short) | Printer Statistics / Test X657 | H 43 11 00 | PrintTest_S_Maintanin_Click → PrintTestShort |
| G130 | Test Page(Long) | Printer Statistics / Test X658 | H 43 16 00 | PrintTest_L_Maintanin_Click → PrintTestLong |
| G131 | Print Even Test | Printer Statistics / Test X659 | PRINT_EVEN_TEST · 650 | PrintTest_EVEN_Maintanin_Click → PrintEvenTest |
| G132 | Continuous Cutting | Printer Statistics / Test X662 | 1D 56 42 00 × count | CutTimes_Maintanin_Btn_Click → CutTimesMaintain |
| G133 | Beeper Test | Printer Statistics / Test X664 | H 43 13 00 | BeepTest_Maintanin_Btn_Click → BeepTest |
| G134 | Open Drawer | Printer Statistics / Test X665 | H 43 14 00 | OpenCashBox_Maintanin_Btn_Click → OpenCashBox |
| G135 | Command test · QR X668 | Printer Statistics / Test X672 | CMD_TEST_QRCODE · 798 | CMDTest_Maintanin_Btn_Click → CMDTestMaintain |
| G136 | Command test · general X669 | Printer Statistics / Test X672 | CMD_TEST_GENERAL · 5622 | CMDTest_Maintanin_Btn_Click → CMDTestMaintain |
| G137 | Command test · page mode X670 | Printer Statistics / Test X672 | CMD_TEST_PAGEMODE · 4143 | CMDTest_Maintanin_Btn_Click → CMDTestMaintain |
| G138 | SDRAM test | Hidden · Printer Statistics / Advanced tests X680 | H 44 10 00 | SDRAMTestBtn_Click → SDRAMTest |
| G139 | Flash test | Hidden · Printer Statistics / Advanced tests X681 | H 44 11 00 | FlashTestBtn_Click → FlashTest |
| G140 | Get Bluetooth name | Printer Statistics / WIFI/Bluetooth X690 | H 30 19 01 → 24 | BTName_Btn_Click → ReadBT |
| G141 | Load Wi-Fi name | Printer Statistics / WIFI/Bluetooth X694 | H 30 20 01 → 24 | WIFINameLoad_Btn_Click → ReadWIFIName |
| G142 | Write Wi-Fi name | Printer Statistics / WIFI/Bluetooth X695 | H 30 20 02 + 16 ACP bytes | WIFINameWirte_Btn_Click → WriteWIFIName |
| G143 | Load Wi-Fi password | Printer Statistics / WIFI/Bluetooth X700 | H 30 21 01 → 24 | WIFIPwdLoad_Btn_Click → ReadWIFIPwd |
| G144 | Write Wi-Fi password | Printer Statistics / WIFI/Bluetooth X701 | H 30 21 02 + 16 ACP bytes | WIFIPwdWrite_Btn_Click → WriteWIFIPwd |
| G145 | Short self-test | Hidden · Factory production / Tests X722 | H 43 11 00 | PrintTest_S_Click → PrintTestShort |
| G146 | Long self-test | Hidden · Factory production / Tests X723 | H 43 16 00 | PrintTest_L_Click → PrintTestLong |
| G147 | Print uniformity test | Hidden · Factory production / Tests X724 | PRINT_EVEN_TEST · 650 | PrintTest_EVEN_Click → PrintEvenTest |
| G148 | Continuous cutting | Hidden · Factory production / Tests X727 | 1D 56 42 00 × count | CutTimesBtn_Click → CutTimesFactory |
| G149 | Beeper test | Hidden · Factory production / Tests X729 | H 43 13 00 | BeepTestBtn_Click → BeepTest |
| G150 | Open drawer | Hidden · Factory production / Tests X730 | H 43 14 00 | OpenCashBoxBtn_Click → OpenCashBox |
| G151 | Command test · QR X733 | Hidden · Factory production / Tests X737 | None · branch discards QR job | CMDTestBtn_Click → CMDTestFactory |
| G152 | Command test · general X734 | Hidden · Factory production / Tests X737 | CMD_TEST_GENERAL · 5622 | CMDTestBtn_Click → CMDTestFactory |
| G153 | Command test · page mode X735 | Hidden · Factory production / Tests X737 | CMD_TEST_PAGEMODE · 4143 | CMDTestBtn_Click → CMDTestFactory |
| G154 | Read information | Hidden · Factory production / Machine information X748 | H 12 01 01 → 70 | RoadPrinterSNFacBtn_Click → RoadPrinterSN |
| G155 | Set serial number | Hidden · Factory production / Machine information X749 | H 12 01 02 + main SN[32] | SetPrinterSNFacBtn_Click → SetPrinterSN |
| G156 | Factory default | Hidden · Factory production X753 | H 41 30 02 then sendALL then H 43 16 00 | FactoryDefaultBtn_Click → cleanPrinterInfo, sendALL, PrintTestLong |
| G157 | Initialize firmware tab | Firmware Upgrade X761 | Local · start HID polling | FWUpdateTab_MouseLeftButtonDown |
| G158 | Reconnect HID | Firmware Upgrade X768 | Local · restart polling | ReconnectBtn_Click |
| G159 | Open and parse HEX | Firmware Upgrade X772 | Local | OpenFWfileBtn_Click |
| G160 | Open raw BIN | Firmware Upgrade X772 | Local | OpenFWfileBtn_Click |
| G161 | Flash firmware | Firmware Upgrade / Download Data X794 | HID ID 01 · 01, 02 addr 00 length, 03 × blocks, 04 | DownloadFWBtn_Click |
| G162 | Show file size | Hidden · X782–783 | Local · callback 2 unused | updata_ui_status_text |
| G163 | Show flash address | Hidden · X780–781 | Local · callback 3 unused | updata_ui_status_text |
| G164 | Chip locked message | Dormant · IAPDialog.xaml L2–8 | Local · callback 8 unused | updata_ui_status_text / widowInitial |
| G165 | Start live status | Status strip X813 | 1F 1B 10 04 00 → 9 each second | StatusMonitorBtn_Click |
| G166 | Stop live status and clear display | Status strip X813 | Local | StatusMonitorBtn_Click |
| G167 | Alternate live status routing | Dormant · no caller | Caller supplies bytes and length | ReadNowStatus in three transport switches |
| G168 | Software date request | Dormant · no caller | 1F 1B 10 05 00 | Command.SW_DATE |
| G169 | Alternative USB port-name lookup | Dormant · X26 | Local · USBPRINT | getUSBPortName |
| G170 | Alternative HID enumeration | Dormant · firmware | Local · SetupDi | Hid.GetHidDeviceList |
| G171 | HID string write | Dormant · firmware | ID 01 + UTF-16LE | HIDInterface.Send(string) |
| G172 | Close window and save target IP | Main window X2 | Local · HKLM IP | Window_Closing / SaveLastIP |
