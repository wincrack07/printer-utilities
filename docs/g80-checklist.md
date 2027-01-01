# G80 Utility function coverage

The [source checklist](specs/g80/SPEC.md#function-checklist) contains 172 entries. Of these, 134 are implemented, 26 are implemented-advanced and 12 are not applicable: 10 on macOS and 2 dormant in the original. See [protocol and platform differences](g80-deviations.md).

**Audit, 2026-12-31.** All 172 rows were checked against the spec. For each row the named symbol exists, a control reaches it, and its bytes match the spec table or `resources/commands.json`. Six gaps were found and fixed:

1. G033 · An Ethernet timed send waited for a nine-byte reply that print data never produces, so the timer stopped after 2 s. It now drops stale input and writes. Covered by `FlowTests.testTimers`.
2. G016, G155 · A serial number over 32 encoded bytes could be cut through a multibyte character. Whole trailing characters are now dropped. Covered by `ProtocolTests.testDynamic`.
3. G017 · OK, N/A, No, Normal, QR and the disconnect minutes had no catalog entry.
4. G017 · Composed confirmation questions had no opening ¿ in Spanish.
5. G009 · The Ethernet target field had no accessibility label.
6. G111–G117 · The black-mark millimetre fields accepted input that nothing uses. They are now disabled with their buttons.

**Review fixes, 2026-12-31.** An independent review confirmed every byte sequence and reported nine behavior issues, now fixed:

1. G161 · Bootloader replies were read only under report ID 01. They are now accepted under any ID with the first byte dropped, like the original's `ReadCompleted`. Covered by `ReviewTests.testFlashAcceptsRepliesUnderAnyReportID`, which drives the real HID inbox with ID 01 and ID 02 replies.
2. G171 · The HID string report put the first character's low byte where the bootloader reads an opcode. The control and its sending path are removed.
3. Serial links closed without draining, so a write followed by close could lose its tail. PrinterKit now drains before closing, bounded by a deadline. Covered by `SerialCloseTests` on a pseudo-terminal.
4. G014 · The probe echo is matched anywhere in the reply. Over Ethernet a missing echo no longer blocks the action and shows a warning instead.
5. G038, G103 · With no baud chosen, Set DIP wrote mask 00 (38400). It is disabled and Write selected leaves the switches out until a baud is chosen or read.
6. G159 · HEX data records under 16 bytes were skipped, shifting the image. They are refused, as are checksum mismatches, with the line number.
7. G168 · The software date request had no call site in the original and its reply was never read. The control is removed.
8. G066 · A cut beeper count or duration of 0 failed the read. It is shown and written back as 1.
9. Quitting is refused while firmware is flashing. Since the merge into Printer Utilities, closing the window is refused too.

No hardware was attached. Byte-level results come from fixtures and mock transports only.

Run `swift test --filter G80CoreTests` for the XCTest cases. A parameter case selects its typed read and write builders. All byte vectors are offline. UI checks below are manual procedures, separate from XCTest. They require no printer and must not open a port. G80 Utility is one of two tools in the Printer Utilities window: select it in the sidebar or press ⌘1–⌘6 (G80 Utility menu). Launch with `-tool g80` to show it, `-tab 0…5` to open a tab or `-console YES` to open the shared hex console. The flags are read only from the command line, are never saved and send nothing.

- **UI-1** Launch with no printer attached. The shared connection bar shows the type and target saved in Printer.ini; nothing is selected or opened. Switch USB, Serial and Network and refresh without connecting. Check that clearing the editor does not send anything. Open and collapse the hex console from the bar. [Transfer](screenshots/app/en/g80-1-transfer.png) · [Hex console](screenshots/app/en/g80-console.png) · [No device](screenshots/app/en/connection-usb-no-device.png)
- **UI-2** Press ⌘2. Clear and restore all inclusion checks. Confirm that software DIP values stay unchanged. [Parameters](screenshots/app/en/g80-2-parameters.png)
- **UI-3** Press ⌘3. Add a small local image and clear the gallery. Check count and download availability. [Logos](screenshots/app/en/g80-3-logos.png)
- **UI-4** Press ⌘4. Inspect the five counters, select all and inspect the Wi-Fi and Bluetooth fields. [Statistics](screenshots/app/en/g80-4-statistics.png)
- **UI-5** Press ⌘5. With no matching HID, try Reconnect and check that file selection and flashing are disabled. [Firmware](screenshots/app/en/g80-5-firmware.png)
- **UI-6** Press ⌘6. Inspect disabled black-mark actions, factory and advanced tests. Open each password dialog and cancel. Check the chip-lock message. [Advanced](screenshots/app/en/g80-6-advanced.png)
- **UI-7** Launch with `-AppleLanguages "(es)"` and check every tab for untranslated text. [Spanish captures](screenshots/app/es/)

| ID | Function | Status | Swift symbol | Test |
| --- | --- | --- | --- | --- |
| G001 | Initialize window and restore last IP | implemented | `AppModel.init` (IP from Printer.ini, kept equal to `Preferences` on every edit), `Model.init` | FlowTests.testPreferences |
| G002 | Refresh devices on USB changes | implemented | `AppModel.monitor, USBAutoDetect.apply, USBPrinterTransport.devices` | UI-1 |
| G003 | Choose RS232 and rescan | implemented | `SharedConnectionBar.body, Model.session` | UI-1, FlowTests.testProbe, ProtocolTests.testDynamic |
| G004 | Select serial device | implemented | `SharedConnectionBar.body, Model.session` | UI-1, FlowTests.testProbe, ProtocolTests.testDynamic |
| G005 | Set host baud and close COM | implemented | `SharedConnectionBar.body, Model.session` | UI-1, FlowTests.testProbe, ProtocolTests.testDynamic |
| G006 | Choose USB and rescan | implemented | `SharedConnectionBar.body, Model.session` | UI-1, FlowTests.testProbe, ProtocolTests.testDynamic |
| G007 | Choose USB printer path | implemented | `SharedConnectionBar.body, Model.session` | UI-1, FlowTests.testProbe, ProtocolTests.testDynamic |
| G008 | Choose Ethernet and rescan | implemented | `SharedConnectionBar.body, Model.session` | UI-1, FlowTests.testProbe, ProtocolTests.testDynamic |
| G009 | Enter TCP target | implemented | `SharedConnectionBar.body, Model.session` | UI-1, FlowTests.testProbe, ProtocolTests.testDynamic |
| G010 | Test RS232 if X36 checked | implemented | `Interface.probe, Session.test` | FlowTests.testProbe, ProtocolTests.testCommands |
| G011 | Test USB if X37 checked | implemented | `Interface.probe, Session.test` | FlowTests.testProbe, ProtocolTests.testCommands |
| G012 | Test Ethernet if X38 checked | implemented | `Interface.probe, Session.test` | FlowTests.testProbe, ProtocolTests.testCommands |
| G013 | Feed and cut on selected target | implemented | `Session.feedAndCut` | FlowTests.testProbe |
| G014 | Check communication before command | implemented | `Session.transaction, Model.review` | FlowTests.testProbeRejectsBadOrShortResponses, FlowTests.testSessionExclusion, ReviewTests.testProbeEchoMatchesAnywhere, ReviewTests.testEthernetProceedsWithoutAProbeReply |
| G015 | Read SN, model, version and date | implemented | `G80.identity, Identity.init, Model.identify` | ProtocolTests.testCommands, ProtocolTests.testParsers |
| G016 | Write serial number | implemented | `G80.serial, Model.writeSerial` | ProtocolTests.testDynamic |
| G017 | Select English | implemented | `L, Localizable.xcstrings` | ProtocolTests.testCatalog |
| G018 | Chinese UI dictionaries | not applicable on macOS — The dormant Chinese WPF dictionaries are outside the English and Spanish localization scope. | `Localizable.xcstrings` | ProtocolTests.testCatalog |
| G019 | Import SettingPara.sp | implemented-advanced | `Parameters.load` | FlowTests.testProfile |
| G020 | Restart Printer | implemented | `G80.restart` | FlowTests.testProbe |
| G021 | Save SettingPara.sp | implemented-advanced | `Parameters.profile` | FlowTests.testProfile |
| G022 | Administrator login | implemented-advanced | `Login.body, Administrator.check` | UI-6, FlowTests.testPreferences |
| G023 | Submit password | implemented-advanced | `Login.body, Administrator.check` | UI-6, FlowTests.testPreferences |
| G024 | Cancel login | implemented-advanced | `Login.body, Administrator.check` | UI-6, FlowTests.testPreferences |
| G025 | Idle logout and control lock | implemented-advanced | `Model.expireAdmin, Model.windowActivityChanged, AppModel.choose, Administrator.expire` | FlowTests.testPreferences<br>AdminTimeoutTests |
| G026 | SN password prompt | implemented-advanced | `Login.body, Administrator.check` | UI-6, FlowTests.testPreferences |
| G027 | Send editor contents | implemented | `G80.transfer, Model.transfer` | ProtocolTests.testEditor |
| G028 | Print one LF | implemented | `G80.line` | ProtocolTests.testCommands |
| G029 | Clear editor | implemented | `TransferPanel.body` | UI-1 |
| G030 | Read text file | implemented | `G80.textFile, TransferPanel.open` | ProtocolTests.testTextFiles |
| G031 | Convert text to hex and back | implemented | `Model.toggleHex, G80.transfer` | ProtocolTests.testEditor |
| G032 | Validate timer interval | implemented | `G80.interval` | ProtocolTests.testEditor |
| G033 | Start periodic send | implemented | `Session.timedSend, Model.timerLoop` | FlowTests.testTimers |
| G034 | Stop periodic send and close target | implemented | `Model.toggleTimer, Session.stop` | FlowTests.testTimers |
| G035 | Select all parameter rows | implemented | `Parameter.selectable, ParameterPanel.body` | UI-2, FlowTests.testBatch |
| G036 | Clear parameter selection | implemented | `Parameter.selectable, ParameterPanel.body` | UI-2, FlowTests.testBatch |
| G037 | Load selected parameters | implemented | `Model.readSelected, Session.readSelected, Session.readAll` | FlowTests.testBatch, FlowTests.testPartialBatch, ReadStateTests |
| G038 | Write selected parameters | implemented | `Model.writeSelected, Parameters.writes, Parameters.sends, Session.send` | FlowTests.testBatch, ReviewTests.testSoftwareDIPNeedsABaud, ReadStateTests |
| G039 | Load IP address | implemented | `Parameter.ip → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G040 | Load gateway | implemented | `Parameter.gateway → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G041 | Load MAC address | implemented | `Parameter.mac → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G042 | Load disconnect time | implemented | `Parameter.disconnect → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G043 | Load client limit | implemented | `Parameter.clients → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G044 | Load network speed | implemented | `Parameter.speed → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G045 | Load DHCP mode | implemented | `Parameter.dhcp → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G046 | Load USB mode | implemented | `Parameter.usb → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G047 | Load USB port policy | implemented | `Parameter.fixed → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G048 | Load code page | implemented | `Parameter.page → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G049 | Load printer language | implemented | `Parameter.language → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G050 | Load Font B support | implemented | `Parameter.fontB → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G051 | Load custom font switch | implemented | `Parameter.custom → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G052 | Load feed direction | implemented | `Parameter.direction → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G053 | Load motor speed switch | implemented | `Parameter.motor → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G054 | Load motor acceleration | implemented | `Parameter.acceleration → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G055 | Load print speed | implemented | `Parameter.printSpeed → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G056 | Load density | implemented | `Parameter.density → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G057 | Load paper-out reprint | implemented | `Parameter.reprint → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G058 | Load paper width | implemented | `Parameter.width → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G059 | Load head-close cut | implemented | `Parameter.headCut → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G060 | Load vertical offset | implemented | `Parameter.offset → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G061 | Load MAC display format | implemented | `Parameter.macDisplay → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G062 | Load QR support | implemented | `Parameter.qr → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G063 | Load test-page logo switch | implemented | `Parameter.logo → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G064 | Load DIP mode | implemented | `Parameter.dip → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G065 | Load software DIP values | implemented | `Parameter.bits → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch |
| G066 | Load cut beeper | implemented | `Parameter.beep → Parameter.read, Parameters.apply` | ProtocolTests.testReadRequests, FlowTests.testBatch, ReviewTests.testCutBeepAcceptsZero |
| G067 | Set IP | implemented | `Parameter.ip → Parameters.write` | ProtocolTests.testDynamic |
| G068 | Set Gateway | implemented | `Parameter.gateway → Parameters.write` | ProtocolTests.testDynamic |
| G069 | Set Mac Addr. | implemented | `Parameter.mac → Parameters.write` | ProtocolTests.testDynamic |
| G070 | Disconnect time | implemented | `Parameter.disconnect → Parameters.write` | ProtocolTests.testOptionWrites |
| G071 | Connections | implemented | `Parameter.clients → Parameters.write` | ProtocolTests.testOptionWrites |
| G072 | Net Speed | implemented | `Parameter.speed → Parameters.write` | ProtocolTests.testOptionWrites |
| G073 | DHCP | implemented | `Parameter.dhcp → Parameters.write` | ProtocolTests.testOptionWrites |
| G074 | USB Mode | implemented | `Parameter.usb → Parameters.write` | ProtocolTests.testOptionWrites |
| G075 | USB Port | implemented | `Parameter.fixed → Parameters.write` | ProtocolTests.testOptionWrites |
| G076 | Enable Beep | implemented | `CutBeep.packet` | ProtocolTests.testDynamic, ProtocolTests.testParsers |
| G077 | Duration | implemented | `CutBeep.packet` | ProtocolTests.testDynamic, ProtocolTests.testParsers |
| G078 | Beep Times | implemented | `CutBeep.packet` | ProtocolTests.testDynamic, ProtocolTests.testParsers |
| G079 | SetCodePage | implemented | `CodePage.setting` | ProtocolTests.testTables |
| G080 | Print Code Page | implemented | `CodePage.printJob` | ProtocolTests.testTables |
| G081 | Set Language | implemented | `Parameter.language → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G082 | FontB | implemented | `Parameter.fontB → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G083 | Customize Font | implemented | `Parameter.custom → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G084 | Feed Direction | implemented | `Parameter.direction → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G085 | Motor Speed | implemented | `Parameter.motor → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G086 | Motor Acce. | implemented | `Parameter.acceleration → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G087 | Speed | implemented | `Parameter.printSpeed → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G088 | Density | implemented | `Parameter.density → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G089 | Reprint PaperOut | implemented | `Parameter.reprint → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G090 | Paper Width | implemented | `Parameter.width → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G091 | Vertical Offset | implemented | `Parameter.offset → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G092 | Mac Display | implemented | `Parameter.macDisplay → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G093 | QRCode | implemented | `Parameter.qr → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G094 | PrintTest With Logo | implemented | `Parameter.logo → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G095 | DIP Switch | implemented | `Parameter.dip → Parameter.setting` | ProtocolTests.testOptionWrites, ProtocolTests.testReadChoices |
| G096 | DIP · Cutter | implemented | `ParameterPanel.switches, DIP.packet` | ProtocolTests.testParsers, ProtocolTests.testReadChoices |
| G097 | DIP · Beeper | implemented | `ParameterPanel.switches, DIP.packet` | ProtocolTests.testParsers, ProtocolTests.testReadChoices |
| G098 | DIP · Density | implemented | `ParameterPanel.switches, DIP.packet` | ProtocolTests.testParsers, ProtocolTests.testReadChoices |
| G099 | DIP · Chinese Prohibited | implemented | `ParameterPanel.switches, DIP.packet` | ProtocolTests.testParsers, ProtocolTests.testReadChoices |
| G100 | DIP · 48/42 Characters | implemented | `ParameterPanel.switches, DIP.packet` | ProtocolTests.testParsers, ProtocolTests.testReadChoices |
| G101 | DIP · Drawer | implemented | `ParameterPanel.switches, DIP.packet` | ProtocolTests.testParsers, ProtocolTests.testReadChoices |
| G102 | DIP baud selection | implemented | `ParameterPanel.switches, DIP.packet` | ProtocolTests.testParsers, ProtocolTests.testReadChoices |
| G103 | Set DIP | implemented | `ParameterPanel.switches, DIP.packet, Parameters.dipWritable` | ProtocolTests.testParsers, ProtocolTests.testReadChoices, ReviewTests.testSoftwareDIPNeedsABaud |
| G104 | HeadClose Cut | implemented | `Parameter.headCut → Parameter.setting` | ProtocolTests.testOptionWrites |
| G105 | Append, convert and preview images | implemented | `GalleryPanel.append, G80.logo` | ProtocolTests.testImages |
| G106 | Clear gallery | implemented | `GalleryPanel.body` | UI-3 |
| G107 | Download Logo | implemented | `G80.logos, Session.send` | FlowTests.testLogo, ProtocolTests.testDynamic |
| G108 | Clear Logo | implemented | `G80.clearLogo` | ProtocolTests.testCommands |
| G109 | Select logo magnification | implemented | `G80.printLogo` | ProtocolTests.testImages, FlowTests.testLogo |
| G110 | Print Logo | implemented | `G80.printLogo` | ProtocolTests.testImages, FlowTests.testLogo |
| G111 | BLine Bill Max Length | not applicable on macOS — No vendor handler or packet exists. The control is shown disabled in Advanced. | `AdvancedPanel.blackMark` | UI-6 |
| G112 | After BLine Detected Test Feed | not applicable on macOS — No vendor handler or packet exists. The control is shown disabled in Advanced. | `AdvancedPanel.blackMark` | UI-6 |
| G113 | BLine Max Width | not applicable on macOS — No vendor handler or packet exists. The control is shown disabled in Advanced. | `AdvancedPanel.blackMark` | UI-6 |
| G114 | After BLine Detected Test Cut | not applicable on macOS — No vendor handler or packet exists. The control is shown disabled in Advanced. | `AdvancedPanel.blackMark` | UI-6 |
| G115 | BLine Detected Feed | not applicable on macOS — No vendor handler or packet exists. The control is shown disabled in Advanced. | `AdvancedPanel.blackMark` | UI-6 |
| G116 | BLine Detected Feed and Cut | not applicable on macOS — No vendor handler or packet exists. The control is shown disabled in Advanced. | `AdvancedPanel.blackMark` | UI-6 |
| G117 | Load black mark settings | not applicable on macOS — No vendor handler or packet exists. The control is shown disabled in Advanced. | `AdvancedPanel.blackMark` | UI-6 |
| G118 | Auto-refresh statistics and status | implemented-advanced | `AdvancedPanel.body, Session.query, Session.status` | FlowTests.testTimers, FlowTests.testMaintenance |
| G119 | Load counters | implemented | `G80.counters, Counter.parse` | ProtocolTests.testParsers, FlowTests.testMaintenance |
| G120 | Select all counters | implemented | `StatisticsPanel.body` | UI-4 |
| G121 | Clear feed lines if X605 checked | implemented | `Counter.feed → Counter.clear, Session.clear` | ProtocolTests.testCommands, FlowTests.testMaintenance |
| G122 | Clear printed lines if X611 checked | implemented | `Counter.printed → Counter.clear, Session.clear` | ProtocolTests.testCommands, FlowTests.testMaintenance |
| G123 | Clear cuts if X617 checked | implemented | `Counter.cuts → Counter.clear, Session.clear` | ProtocolTests.testCommands, FlowTests.testMaintenance |
| G124 | Clear head openings if X623 checked | implemented | `Counter.opened → Counter.clear, Session.clear` | ProtocolTests.testCommands, FlowTests.testMaintenance |
| G125 | Clear paper outs if X629 checked | implemented | `Counter.empty → Counter.clear, Session.clear` | ProtocolTests.testCommands, FlowTests.testMaintenance |
| G126 | Clear error count | implemented-advanced | `Counter.errors → Counter.clear, Session.clear` | ProtocolTests.testCommands, FlowTests.testMaintenance |
| G127 | Clear all counters at once | implemented-advanced | `G80.clearAll` | FlowTests.testMaintenance |
| G128 | Read status, voltage and temperature | implemented | `Session.status, Status.init` | FlowTests.testTimers, ProtocolTests.testParsers |
| G129 | Test Page(Short) | implemented | `PrinterTest.short → PrinterTest.packet` | ProtocolTests.testCommands |
| G130 | Test Page(Long) | implemented | `PrinterTest.long → PrinterTest.packet` | ProtocolTests.testCommands |
| G131 | Print Even Test | implemented | `PrinterTest.uniformity → PrinterTest.packet` | ProtocolTests.testCommands |
| G132 | Continuous Cutting | implemented | `Session.cuts` | FlowTests.testMaintenance |
| G133 | Beeper Test | implemented | `PrinterTest.beep → PrinterTest.packet` | ProtocolTests.testCommands |
| G134 | Open Drawer | implemented | `PrinterTest.drawer → PrinterTest.packet` | ProtocolTests.testCommands |
| G135 | Command test · QR X668 | implemented | `PrinterTest.qr → PrinterTest.jobs` | ProtocolTests.testCommands |
| G136 | Command test · general X669 | implemented | `PrinterTest.general → PrinterTest.jobs` | ProtocolTests.testCommands |
| G137 | Command test · page mode X670 | implemented | `PrinterTest.page → PrinterTest.jobs` | ProtocolTests.testCommands |
| G138 | SDRAM test | implemented-advanced | `PrinterTest.sdram → PrinterTest.packet` | ProtocolTests.testCommands |
| G139 | Flash test | implemented-advanced | `PrinterTest.flash → PrinterTest.packet` | ProtocolTests.testCommands |
| G140 | Get Bluetooth name | implemented | `Wireless.bluetooth → Wireless.read, Wireless.parse` | ProtocolTests.testCommands, ProtocolTests.testParsers |
| G141 | Load Wi-Fi name | implemented | `Wireless.name → Wireless.read, Wireless.parse` | ProtocolTests.testCommands, ProtocolTests.testParsers |
| G142 | Write Wi-Fi name | implemented | `Wireless.name → Wireless.write` | ProtocolTests.testDynamic |
| G143 | Load Wi-Fi password | implemented | `Wireless.password → Wireless.read, Wireless.parse` | ProtocolTests.testCommands, ProtocolTests.testParsers |
| G144 | Write Wi-Fi password | implemented | `Wireless.password → Wireless.write` | ProtocolTests.testDynamic |
| G145 | Short self-test | implemented-advanced | `PrinterTest.short → PrinterTest.packet` | ProtocolTests.testCommands |
| G146 | Long self-test | implemented-advanced | `PrinterTest.long → PrinterTest.packet` | ProtocolTests.testCommands |
| G147 | Print uniformity test | implemented-advanced | `PrinterTest.uniformity → PrinterTest.packet` | ProtocolTests.testCommands |
| G148 | Continuous cutting | implemented-advanced | `Session.cuts` | FlowTests.testMaintenance |
| G149 | Beeper test | implemented-advanced | `PrinterTest.beep → PrinterTest.packet` | ProtocolTests.testCommands |
| G150 | Open drawer | implemented-advanced | `PrinterTest.drawer → PrinterTest.packet` | ProtocolTests.testCommands |
| G151 | Command test · QR X733 | implemented-advanced | `PrinterTest.qr → PrinterTest.jobs` | ProtocolTests.testCommands |
| G152 | Command test · general X734 | implemented-advanced | `PrinterTest.general → PrinterTest.jobs` | ProtocolTests.testCommands |
| G153 | Command test · page mode X735 | implemented-advanced | `PrinterTest.page → PrinterTest.jobs` | ProtocolTests.testCommands |
| G154 | Read information | implemented-advanced | `G80.identity, Identity.init, Model.identify` | ProtocolTests.testCommands, ProtocolTests.testParsers |
| G155 | Set serial number | implemented-advanced | `G80.serial, Model.writeSerial` | ProtocolTests.testDynamic |
| G156 | Factory default | implemented-advanced | `Session.factory` | FlowTests.testMaintenance |
| G157 | Initialize firmware tab | implemented | `FirmwarePanel.body, HIDTransport.discover` | UI-5 |
| G158 | Reconnect HID | implemented | `FirmwarePanel.body, HIDTransport.discover` | UI-5 |
| G159 | Open and parse HEX | implemented | `Firmware.init(hex:progress:)` | FlowTests.testFirmware, ReviewTests.testHexRefusesShortRecordsAndBadChecksums, FirmwareAddressTests, FirmwareStartAddressTests |
| G160 | Open raw BIN | implemented | `Firmware.init(binary:)` | FlowTests.testFirmware |
| G161 | Flash firmware | implemented | `Model.flash, Updater.flash, Firmware.erase, Firmware.blocks, HIDTransport.getNextInputReport` | FlowTests.testFirmware, FlowTests.testFirmwareFailure, FlowTests.testFirmwareOptionTimeout, ReviewTests.testFlashAcceptsRepliesUnderAnyReportID, ReviewTests.testFlashStopsOnAFailedEraseUnderReportID2, FlashPinTests |
| G162 | Show file size | implemented | `Firmware.bytes, FirmwarePanel.body` | FlowTests.testFirmware |
| G163 | Show flash address | implemented | `Firmware.address, FirmwarePanel.body` | FlowTests.testFirmware |
| G164 | Chip locked message | implemented-advanced | `AdvancedPanel.body` | UI-6 |
| G165 | Start live status | implemented | `Model.timerLoop, Session.tick` | FlowTests.testTimers |
| G166 | Stop live status and clear display | implemented | `Model.toggleTimer, Session.stop` | FlowTests.testTimers |
| G167 | Alternate live status routing | implemented-advanced | `Session.query, Status.init` | FlowTests.testTimers, ProtocolTests.testParsers |
| G168 | Software date request | not applicable — No call site in the original. The constant is defined but never sent and no reply is read, so no control is offered. | `G80.softwareDate` | ProtocolTests.testCommands |
| G169 | Alternative USB port-name lookup | not applicable on macOS — USBPRINT registry paths exist only on Windows. macOS enumerates printer-class interfaces. | `USBPrinter.displayName` | UI-1 |
| G170 | Alternative HID enumeration | not applicable on macOS — SetupDi is Windows-only. IOHIDManager provides device discovery. | `HIDTransport.discover` | UI-5 |
| G171 | HID string write | not applicable — Dormant in the original and unsafe. Typed text in an ID 01 report puts the first character where the bootloader reads an opcode (02 erase, 03 write, 04 leave), so no control is offered. | — | — |
| G172 | Close window and save target IP | implemented | `Model.close, Preferences.save` | FlowTests.testPreferences |
