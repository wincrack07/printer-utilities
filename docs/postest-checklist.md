# POS Printer Test: function checklist

Every row of `docs/specs/postest/SPEC.md` §6, with how the macOS app covers it. Symbols in `Sources/POSTestCore` and `Apps/PrinterUtilities` (POS views in `POS/`, the shared connection bar in `ConnectionBar.swift`). Tests in `Tests/POSTestCoreTests`. "UI render" means the control was checked by launching the app and rendering the window or sheet (see `docs/screenshots/app/`; select POS Printer Test in the sidebar or launch with `-tool pos`); no printer was attached, so no row is hardware-verified. "(confirmed)" means the action asks for confirmation first.

**Totals:** 159 rows. 153 implemented, 6 not applicable on macOS (rows 3, 34, 49, 50, 104, 113).

| # | Function | Status | Swift symbol | Test |
|---|---|---|---|---|
| 1 | Port select LPT/COM/USB/NET | Implemented | `SharedConnectionBar` (USB/Serial/Network picker: COM is Serial, NET is Network), `POSSettings.target`, `POSTarget`; LPT dropped (macOS has no parallel ports; a stored Port Select=0 loads as NET) | `SettingsAndFlowTests.testLoadOriginalPrinterINI`<br>`SettingsAndFlowTests.testDefaultsAndFiles` |
| 2 | Printer type POS-58/76/80 | Implemented | `POSPortPanel`, `PrinterModel`, `POSSettings.model` | `MainCommandTests.testTraditionalSamplesEndWithMainCut` |
| 3 | LPT port combo | N/A | No parallel ports on macOS; LPT name kept in the INI for round trip only | `SettingsAndFlowTests.testRoundTripPreservesOriginalLines` |
| 4 | COM port combo | Implemented | `SharedConnectionBar` (Serial: device picker, /dev/cu.*), `POSSettings.serialPath` | `SettingsAndFlowTests.testSerialConfiguration` |
| 5 | Baud combo | Implemented | `SharedConnectionBar` (Serial), `POSOptions.baudRates`, `POSSettings.serialConfiguration` | `SettingsAndFlowTests.testSerialConfiguration` |
| 6 | Flow control combo | Implemented | `SharedConnectionBar` (Serial), `POSFlowControl.serialFlow` | `SettingsAndFlowTests.testSerialConfiguration` |
| 7 | Refresh (local IP) | Implemented | `NetPanel`, `POSAppModel.refreshLocalIP`, `LANTools.localAddresses` | `LANTests.testSetNewIPReportsSubnetMismatch` |
| 8 | Connect (test) | Implemented | `POSAppModel.connectTest`, `LANTools.connectTest` | `LANTests.testConnectTest` |
| 9 | Set New IP | Implemented | `POSAppModel.setNewIP`, `LANTools.setNewIP`, `POSCommand.setIP`, `POSCommand.setIPOverPort` (confirmed) | `MainCommandTests.testSetIPAndNewID`<br>`LANTests.testSetNewIPOverNETUsesAdminPort`<br>`LANTests.testSetNewIPReportsSubnetMismatch`<br>`LANTests.testSetNewIPAndNewIDOverPort` |
| 10 | New ID | Implemented | `POSAppModel.setNewID`, `LANTools.newID`, `POSCommand.newIDOverAdmin`, `POSCommand.newIDOverPort` (confirmed) | `MainCommandTests.testSetIPAndNewID`<br>`LANTests.testNewIDOverNET`<br>`LANTests.testSetNewIPAndNewIDOverPort` |
| 11 | Ping | Implemented | `PingSheet`, `LANTools.ping`, `LANTools.icmpPinger` | `LANTests.testPingLoop`<br>`LANTests.testPingLoopbackWithICMP` |
| 12 | Auto Set IP | Implemented | `NetPanel` → `AutoIPSheet` [screenshot](screenshots/app/en/pos-sheet-autoip.png) | `LANTests.testSearchOverLoopback` |
| 13 | NetMonitor | Implemented | `NetPanel` → `NetMonitorView` window [screenshot](screenshots/app/en/pos-netmonitor.png) | `LANTests.testMonitorPollsAndReconnects` |
| 14 | DHCP Open | Implemented | `NetPanel`, `POSCommand.dhcp(enabled: true)` (confirmed) | `MainCommandTests.testDHCP`<br>`EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 15 | DHCP Close | Implemented | `NetPanel`, `POSCommand.dhcp(enabled: false)` (confirmed) | `MainCommandTests.testDHCP`<br>`EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 16 | Print (send content) | Implemented | `POSAppModel.printContent`, `PrintJobBuilder.job`, `ContentBuffer.payload` | `SettingsAndFlowTests.testPrintJobCopiesNumberingAndTimestamp`<br>`SettingsAndFlowTests.testContentPayloadAndToggle`<br>`LinkQueueTests.testCancelledQueuedSendWritesNothing` |
| 17 | Rep count + spin | Implemented | `ContentPanel` (Rep field + stepper), `PrintJobBuilder.job(copies:)` | `SettingsAndFlowTests.testPrintJobCopiesNumberingAndTimestamp` |
| 18 | NO. prefix | Implemented | `ContentPanel` (No.), `PrintJobBuilder.job(numbered:)` | `SettingsAndFlowTests.testPrintJobCopiesNumberingAndTimestamp` |
| 19 | Timestamp append | Implemented | `ContentPanel` (Timestamp), `PrintJobBuilder.job(timestamp:)`, `PrintJobBuilder.clockText` | `SettingsAndFlowTests.testPrintJobCopiesNumberingAndTimestamp` |
| 20 | HEX toggle | Implemented | `POSAppModel.toggleHex`, `ContentBuffer.toggledHex`, `POSHex.parse/format` | `SettingsAndFlowTests.testHexParser`<br>`SettingsAndFlowTests.testContentPayloadAndToggle` |
| 21 | Clear | Implemented | `POSAppModel.clearContent` | `SettingsAndFlowTests.testContentPayloadAndToggle` |
| 22 | AutoSend | Implemented | `POSAppModel.setAutoSend`, `AutoSend.run` | `SettingsAndFlowTests.testAutoSendWithFakeClock`<br>`SettingsAndFlowTests.testAutoSendClampsCycleAndStopsOnError`<br>`LinkQueueTests.testAutoSendTickWaitsForMultiStepLogoDownload` |
| 23 | Cycle (ms) | Implemented | `ContentPanel` (Cycle), `AutoSend.cycleRange`, `AutoSend.defaultCycle` | `SettingsAndFlowTests.testAutoSendClampsCycleAndStopsOnError` |
| 24 | CutPaper (AutoSend) | Implemented | `PrintJobBuilder.autoSendPayload`, `POSCommand.autoSendCut` | `MainCommandTests.testMainWindowCommands`<br>`SettingsAndFlowTests.testAutoSendWithFakeClock` |
| 25 | Content tabs 1/2/3 | Implemented | `ContentPanel` (1/2/3 picker), `POSAppModel.tabs`, `POSSettings` InputBox keys | `SettingsAndFlowTests.testLoadOriginalPrinterINI` |
| 26 | Content edit, drag-drop file | Implemented | `ContentPanel.onDrop`, `POSAppModel.load` | `SettingsAndFlowTests.testDefaultsAndFiles` |
| 27 | Cut Paper | Implemented | `ActionBar`, `POSCommand.cutPaper` | `MainCommandTests.testMainWindowCommands` |
| 28 | Open cash drawer | Implemented | `ActionBar`, `POSCommand.openCashDrawer` | `MainCommandTests.testMainWindowCommands` |
| 29 | Traditional sample | Implemented | `ActionBar`, `POSCommand.traditional`, `POSSamples.traditional` | `MainCommandTests.testTraditionalSamplesEndWithMainCut`<br>`MainCommandTests.testBundledSamples` |
| 30 | Driver Print | Implemented | `ActionBar` → `DriverTestSheet` [screenshot](screenshots/app/en/pos-sheet-driver.png) | `SettingsAndFlowTests.testDriverTestText` |
| 31 | Print self test page | Implemented | `ActionBar`, `POSCommand.selfTest` | `MainCommandTests.testMainWindowCommands`<br>`EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 32 | Restore factory | Implemented | `ActionBar` (confirmed), `POSCommand.restoreFactory` | `MainCommandTests.testMainWindowCommands`<br>`EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 33 | Advanced | Implemented | `ActionBar` → `AdvancedView` window [screenshot](screenshots/app/en/pos-advanced.png) | UI render |
| 34 | English / 中文 button | N/A | Replaced by the system language: English and Spanish in `Localizable.xcstrings` [screenshot](screenshots/app/es/pos-main.png) | UI render |
| 35 | Clock | Implemented | `MainView` (`TimelineView`), `PrintJobBuilder.clockText` | `SettingsAndFlowTests.testPrintJobCopiesNumberingAndTimestamp` |
| 36 | Status line | Implemented | `MainView` status, `POSAppModel.status`, `POSAppModel.message(for:)` | UI render |
| 37 | File > New | Implemented | `POSCommands` → `POSAppModel.newFile` | UI render |
| 38 | File > Open… | Implemented | `POSCommands` → `POSAppModel.openFile`, `POSAppModel.load` | `SettingsAndFlowTests.testDefaultsAndFiles` |
| 39 | File > Select all | Implemented | Standard Edit > Select All (⌘A) on the content editor | UI (system) |
| 40 | File > Save | Implemented | `POSCommands` → `POSAppModel.saveFile(as: false)` | UI render |
| 41 | File > Save As… | Implemented | `POSCommands` → `POSAppModel.saveFile(as: true)` | UI render |
| 42 | File > Close | Implemented | `POSCommands` → `POSAppModel.closeFile` | UI render |
| 43 | File > Print… | Implemented | `POSCommands` → `POSAppModel.printContent` | `SettingsAndFlowTests.testPrintJobCopiesNumberingAndTimestamp` |
| 44 | File > Exit | Implemented | Standard Printer Utilities > Quit (⌘Q); settings are saved on every change | UI (system) |
| 45 | Advanced > Com Settings | Implemented | POS Printer Test > Port Settings… → `PortSettingsSheet` [screenshot](screenshots/app/en/pos-sheet-port.png) | `SettingsAndFlowTests.testSerialConfiguration` |
| 46 | Advanced > BlackMark | Implemented | POS Printer Test > Black Mark… → `BlackMarkSheet` [screenshot](screenshots/app/en/pos-sheet-bm80.png) | `EmulatedCaptureTests.testBlackMarkStandardCaptures` |
| 47 | Advanced > Net Settings | Implemented | POS Printer Test > Net Settings… → `NetSettingsSheet` [screenshot](screenshots/app/en/pos-sheet-net.png) | `DialogCommandTests.testNetSettings` |
| 48 | Logo > Logo Down | Implemented | POS Printer Test > Logo Download… (⌘L) → `NVLogoSheet` [screenshot](screenshots/app/en/pos-sheet-nv1.png) | `DIPAndLogoTests.testFSQDownload` |
| 49 | Language > English / 中文 | N/A | Replaced by the system language (`Localizable.xcstrings`, en + es) | UI render |
| 50 | Help > Printer Help | N/A | Disabled in the original (no handler); omitted | — |
| 51 | Help > About Printer | Implemented | Standard About panel (app menu) | UI (system) |
| 52 | Set Delta | Implemented | `AdvancedView`, `POSCommand.setDelta` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`DialogCommandTests.testAdvancedRangesAndTables` |
| 53 | Print H | Implemented | `AdvancedView`, `POSCommand.printH` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 54 | P76 density Set | Implemented | `AdvancedView`, `POSCommand.p76Density` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 55 | Set Buzzer | Implemented | `AdvancedView`, `POSCommand.buzzer` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 56 | SetCodePage | Implemented | `AdvancedView`, `POSCommand.setPrinterCodePage`, `PrinterCodePage.all` | `DialogCommandTests.testPrinterCodePages` |
| 57 | PrintCodePage | Implemented | `AdvancedView`, `POSCommand.printCodePageTable` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 58 | Print BarCode | Implemented | `AdvancedView`, `POSCommand.barcodeTest`, `BarcodeSymbology` | `DialogCommandTests.testBarcodeTest` |
| 59 | Set Sensitivity (+SensH) | Implemented | `AdvancedView`, `POSCommand.sensitivity` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`EmulatedCaptureTests.testSensitivityHighSendMatchesCapture` |
| 60 | Set BaudRate | Implemented | `AdvancedView` (confirmed), `POSCommand.printerBaudRate` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 61 | USB Printing | Implemented | `AdvancedView` (confirmed), `POSCommand.usbMode(virtualCOM: false)` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 62 | Virtual COM | Implemented | `AdvancedView` (confirmed), `POSCommand.usbMode(virtualCOM: true)` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 63 | Fix USB | Implemented | `AdvancedView` (confirmed), `POSCommand.usbSerialNumber(fixed: true)`; the shared bar's USB picker offers one printer or Any printer (first available) | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`SettingsAndFlowTests.testUSBKeepsPortOpenThenClosesWhenIdle` |
| 64 | Random USB | Implemented | `AdvancedView` (confirmed), `POSCommand.usbSerialNumber(fixed: false)` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 65 | Cut With Beep Set | Implemented | `AdvancedView`, `POSCommand.cutWithBeep` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 66 | Set Width | Implemented | `AdvancedView`, `POSCommand.paperWidth` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`DialogCommandTests.testAdvancedRangesAndTables` |
| 67 | Close-lid cut Set | Implemented | `AdvancedView`, `POSCommand.closeLid` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches` |
| 68 | Set Density | Implemented | `AdvancedView`, `POSCommand.density` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`DialogCommandTests.testAdvancedRangesAndTables` |
| 69 | Alarm Set | Implemented | `AdvancedView`, `POSCommand.alarm` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`DialogCommandTests.testAdvancedRangesAndTables` |
| 70 | Language Set | Implemented | `AdvancedView`, `POSCommand.fontLanguage` | `EmulatedCaptureTests.testLanguageAndReplayCaptures` |
| 71 | Replay Set | Implemented | `AdvancedView`, `POSCommand.replay` | `EmulatedCaptureTests.testLanguageAndReplayCaptures` |
| 72 | InputBox Codepage SET | Implemented | `AdvancedView`, `WindowsCodePage.supported`, `POSSettings.encoding` | `DialogCommandTests.testWindowsCodePages`<br>`SettingsAndFlowTests.testRoundTripPreservesOriginalLines` |
| 73 | Open File send | Implemented | `AdvancedView`, `POSAppModel.sendFile` | UI render |
| 74 | Set 80 BlackMark | Implemented | `AdvancedView` → `BlackMarkSheet(units: .standard)` [screenshot](screenshots/app/en/pos-sheet-bm80.png) | `EmulatedCaptureTests.testBlackMarkStandardCaptures` |
| 75 | Set 76 BlackMark | Implemented | `AdvancedView` → `BlackMarkSheet(units: .p76)` [screenshot](screenshots/app/en/pos-sheet-bm76.png) | `DialogCommandTests.testBlackMarkUnits`<br>`EmulatedCaptureTests.testBlackMark76Captures`<br>`SettingsAndFlowTests.testHostilePrinterINIKeepsDefaults` |
| 76 | Queuing Set | Implemented | `AdvancedView` → `QueuingSheet` [screenshot](screenshots/app/en/pos-sheet-queue.png) | `DialogCommandTests.testQueuingTicket` |
| 77 | Set Paper saving | Implemented | `AdvancedView` → `PaperSavingSheet` [screenshot](screenshots/app/en/pos-sheet-paper.png) | `DialogCommandTests.testPaperSaving` |
| 78 | NV Download (1c 70) | Implemented | `AdvancedView` → `NVLogoSheet` [screenshot](screenshots/app/en/pos-sheet-nv1.png) | `DIPAndLogoTests.testFSQDownload` |
| 79 | NV Download (1d 28) | Implemented | `AdvancedView` → `NVLogo2Sheet` [screenshot](screenshots/app/en/pos-sheet-nv2.png) | `DIPAndLogoTests.testGS8LDownloadLengths` |
| 80 | (hidden) raster print | Implemented | Exposed: `AdvancedView` → `RasterSheet` [screenshot](screenshots/app/en/pos-sheet-raster.png) | `DIPAndLogoTests.testRasterPrint` |
| 81 | Print 2D Barcode | Implemented | `AdvancedView` → `QRSheet` [screenshot](screenshots/app/en/pos-sheet-qr.png) | `DialogCommandTests.testQRCommands` |
| 82 | Set P76 DIP | Implemented | `AdvancedView` → `DIPSheet(.p76e)` [screenshot](screenshots/app/en/pos-sheet-dip76.png) | `DIPAndLogoTests.testP76EBitMap` |
| 83 | Set P58 DIP | Implemented | `AdvancedView` → `DIPSheet(.p58)` [screenshot](screenshots/app/en/pos-sheet-dip58.png) | `DIPAndLogoTests.testP58BitMap` |
| 84 | Set P80 DIP | Implemented | `AdvancedView` → `DIPSheet(.p80)` [screenshot](screenshots/app/en/pos-sheet-dip80.png) | `DIPAndLogoTests.testP80BitMap` |
| 85 | Set Net | Implemented | `AdvancedView` → `NetSettingsSheet` [screenshot](screenshots/app/en/pos-sheet-net.png) | `DialogCommandTests.testNetSettings` |
| 86 | Set Bluetooth | Implemented | `AdvancedView` → `BluetoothSheet` [screenshot](screenshots/app/en/pos-sheet-bt.png) | `DialogCommandTests.testBluetooth` |
| 87 | Black mark ON | Implemented | `BlackMarkSheet`, `BlackMark.on` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`EmulatedCaptureTests.testBlackMarkStandardCaptures` |
| 88 | Black mark OFF | Implemented | `BlackMarkSheet`, `BlackMark.off` | `EmulatedCaptureTests.testEveryAdvancedCaptureMatches`<br>`EmulatedCaptureTests.testBlackMarkStandardCaptures` |
| 89 | Max length | Implemented | `BlackMarkSheet`, `BlackMark.maxLengthCommand` | `EmulatedCaptureTests.testBlackMarkStandardCaptures`<br>`DialogCommandTests.testBlackMarkUnits` |
| 90 | Max width | Implemented | `BlackMarkSheet`, `BlackMark.maxWidthCommand` | `EmulatedCaptureTests.testBlackMarkStandardCaptures`<br>`DialogCommandTests.testBlackMarkUnits` |
| 91 | Cut offset | Implemented | `BlackMarkSheet`, `BlackMark.cutOffsetCommand`, `BlackMark.cutOffsetUnits` | `EmulatedCaptureTests.testBlackMarkStandardCaptures`<br>`DialogCommandTests.testBlackMarkUnits`<br>`EmulatedCaptureTests.testBlackMark76Captures` |
| 92 | Print-start offset | Implemented | `BlackMarkSheet`, `BlackMark.printStartCommand`, `BlackMark.printStartUnits` (no carry bug) | `EmulatedCaptureTests.testBlackMarkStandardCaptures`<br>`DialogCommandTests.testBlackMarkUnits`<br>`EmulatedCaptureTests.testBlackMark76Captures` |
| 93 | Feed to next print (test) | Implemented | `BlackMarkSheet`, `BlackMark.feedToNextPrintTest` | `EmulatedCaptureTests.testBlackMarkTestTicketsMatchCaptures` |
| 94 | Feed to next cut (test) | Implemented | `BlackMarkSheet`, `BlackMark.feedToNextCutTest` | `EmulatedCaptureTests.testBlackMarkTestTicketsMatchCaptures` |
| 95 | Print one ticket (test) | Implemented | `BlackMarkSheet`, `BlackMark.printTicketTest` | `EmulatedCaptureTests.testBlackMarkTestTicketsMatchCaptures` |
| 96 | Offset direction | Implemented | `BlackMarkSheet`, `BlackMark.Direction` | `EmulatedCaptureTests.testBlackMarkStandardCaptures` |
| 97 | Open bitmap (FS q dialog) | Implemented | `BitmapPanel`, `chooseBitmap`, `POSBitmap.load`, `POSBitmap.reportedSize` | `DIPAndLogoTests.testSampleLogos`<br>`DIPAndLogoTests.testColorRefThreshold` |
| 98 | Download bitmap (FS q) | Implemented | `NVLogoSheet` (confirmed), `POSLogo.fsqDownload` | `DIPAndLogoTests.testFSQDownload` |
| 99 | Print bitmap (FS p) | Implemented | `NVLogoSheet`, `POSLogo.fspPrint` | `DIPAndLogoTests.testFSPPrintAndClear` |
| 100 | Clear bitmap | Implemented | `NVLogoSheet` (confirmed), `POSLogo.fsqClear` | `DIPAndLogoTests.testFSPPrintAndClear` |
| 101 | Mode radios (FS p) | Implemented | `ScalePicker`, `LogoScale` | `DIPAndLogoTests.testFSPPrintAndClear` |
| 102 | Cut after print (FS p) | Implemented | `NVLogoSheet`, `POSLogo.fspPrint(cut:)` | `DIPAndLogoTests.testFSPPrintAndClear` |
| 103 | Multi-logo download | Implemented | `NVLogoSheet` → `MultiLogoSheet` [screenshot](screenshots/app/en/pos-sheet-multi.png) | `DIPAndLogoTests.testMultiLogoDownload`<br>`LinkQueueTests.testAutoSendTickWaitsForMultiStepLogoDownload` |
| 104 | (hidden) Save bitmap data / Bin | N/A | No-op controls with no handler in the original; omitted | — |
| 105 | Open bitmap (GS 8 L dialog) | Implemented | `NVLogo2Sheet`, `BitmapPanel` | `DIPAndLogoTests.testSampleLogos` |
| 106 | Download (GS 8 L) | Implemented | `NVLogo2Sheet` (confirmed), `POSLogo.gs8LDownload` (k+9 default, Standard Length toggle for k+11) | `DIPAndLogoTests.testGS8LDownloadLengths` |
| 107 | Print (GS ( L fn 69) | Implemented | `NVLogo2Sheet`, `POSLogo.gsLPrint` | `DIPAndLogoTests.testGSLPrintAndClear` |
| 108 | Clear one | Implemented | `NVLogo2Sheet` (confirmed), `POSLogo.gsLClear` | `DIPAndLogoTests.testGSLPrintAndClear` |
| 109 | Clear all | Implemented | `NVLogo2Sheet` (confirmed), `POSLogo.gsLClearAll` | `DIPAndLogoTests.testGSLPrintAndClear` |
| 110 | kc1 / kc2 | Implemented | `NVLogo2Sheet`, `POSLogo.validateKeyCode` | `DIPAndLogoTests.testGSLPrintAndClear` |
| 111 | Mode radios (GS ( L) | Implemented | `ScalePicker`, `LogoScale.factors` | `DIPAndLogoTests.testGSLPrintAndClear` |
| 112 | Cut after print (GS ( L) | Implemented | `NVLogo2Sheet`, `POSLogo.gsLPrint(cut:)` | `DIPAndLogoTests.testGSLPrintAndClear` |
| 113 | (hidden) horizontal / vertical scan | N/A | Menu items with no effect in the original; omitted | — |
| 114 | Browse bmp 1..6 | Implemented | `MultiLogoSheet` (six rows, … buttons) | `DIPAndLogoTests.testMultiLogoDownload` |
| 115 | Download (multi FS q) | Implemented | `MultiLogoSheet` (confirmed), `POSLogo.fsqMultiDownload` | `DIPAndLogoTests.testMultiLogoDownload` |
| 116 | Open bitmap (raster) | Implemented | `RasterSheet`, `BitmapPanel` | `DIPAndLogoTests.testRasterPrint` |
| 117 | Print bitmap (GS v 0) | Implemented | `RasterSheet`, `POSLogo.rasterPrint` | `DIPAndLogoTests.testRasterPrint` |
| 118 | Print width combo | Implemented | `RasterSheet`, `POSOptions.rasterWidths` | `DIPAndLogoTests.testRasterPrint` |
| 119 | Send QR (GS ( k) | Implemented | `QRSheet`, `QRTest.commands` | `DialogCommandTests.testQRCommands` |
| 120 | Generate preview | Implemented | `QRSheet.generate`, `QRTest.preview` (PrinterKit `QRCodeImage`, no DLL) | `DialogCommandTests.testQRCommands` |
| 121 | Clear text | Implemented | `QRSheet` Clear | UI render |
| 122 | Back (QR) | Implemented | `SheetFrame` Done (⎋) | UI render |
| 123 | Cut (QR) | Implemented | `QRSheet`, `QRTest.cut` | `DialogCommandTests.testQRCommands` |
| 124 | ECC / Scale combos | Implemented | `QRSheet`, `QRTest.eccIndex/scale`, `POSSettings` [QR] | `DialogCommandTests.testQRCommands`<br>`SettingsAndFlowTests.testLoadOriginalPrinterINI`<br>`SettingsAndFlowTests.testQRDefaultsAndStoredValues` |
| 125 | P76E DIP Set | Implemented | `DIPSheet` (confirmed), `DIPModel.p76e.encode/command` | `DIPAndLogoTests.testP76EBitMap`<br>`DIPAndLogoTests.testDIPIniValues`<br>`DIPAndLogoTests.testDIPSwitchStorage` |
| 126 | P58 DIP Set | Implemented | `DIPSheet` (confirmed), `DIPModel.p58.encode/command` | `DIPAndLogoTests.testP58BitMap`<br>`DIPAndLogoTests.testDIPIniValues`<br>`DIPAndLogoTests.testDIPSwitchStorage` |
| 127 | P80 DIP Set | Implemented | `DIPSheet` (confirmed), `DIPModel.p80.encode/command` | `DIPAndLogoTests.testP80BitMap`<br>`DIPAndLogoTests.testDIPIniValues`<br>`DIPAndLogoTests.testDIPSwitchStorage` |
| 128 | Set IP | Implemented | `NetSettingsSheet` (confirmed), `NetSettings.setIPCommand` | `DialogCommandTests.testNetSettings` |
| 129 | Set mask | Implemented | `NetSettingsSheet` (confirmed), `NetSettings.setMaskCommand` | `DialogCommandTests.testNetSettings` |
| 130 | Set gateway | Implemented | `NetSettingsSheet` (confirmed), `NetSettings.setGatewayCommand` | `DialogCommandTests.testNetSettings` |
| 131 | Set all three | Implemented | `NetSettingsSheet` (confirmed), `NetSettings.setAddressCommand` | `DialogCommandTests.testNetSettings` |
| 132 | WiFi set | Implemented | `NetSettingsSheet` (confirmed), `NetSettings.wifiCommand` | `DialogCommandTests.testNetSettings` |
| 133 | Set all | Implemented | `NetSettingsSheet` (confirmed), `NetSettings.setAllCommand` | `DialogCommandTests.testNetSettings` |
| 134 | CMD Set | Implemented | `NetSettingsSheet` (confirmed), `NetSettings.commandSetCommand` | `DialogCommandTests.testNetSettings` |
| 135 | Back (Net Settings) | Implemented | `SheetFrame` Done (⎋) | UI render |
| 136 | Bluetooth Set | Implemented | `BluetoothSheet` (confirmed), `BluetoothSettings.command` | `DialogCommandTests.testBluetooth` |
| 137 | Start monitoring | Implemented | `NetMonitorView`, `POSAppModel.startNetMonitor`, `NetMonitorModel.start`, `NetMonitor.run`, `NetMonitor.poll` | `LANTests.testMonitorPollsAndReconnects`<br>`LANTests.testMonitorRetriesFailedConnect`<br>`LANTests.testMonitorLEDRules`<br>`NetMonitorTests.testMonitorShowsItsHostAndLogsTraffic` |
| 138 | Stop monitoring | Implemented | `NetMonitorModel.stop`, `NetMonitor.allBlack` | `LANTests.testMonitorLEDRules`<br>`NetMonitorTests.testEditingTheHostStopsTheMonitorUntilStartedAgain` |
| 139 | Back (Net Monitor) | Implemented | Closing the Net Monitor window stops monitoring | UI render |
| 140 | Search | Implemented | `AutoIPSheet.search`, `AutoIP.search`, `AutoIP.findPacket`, `AutoIP.parseReply` | `LANTests.testFoundReplyLayout`<br>`LANTests.testSearchDeduplicatesByMAC`<br>`LANTests.testSearchOverLoopback` |
| 141 | Device list (double-click) | Implemented | `AutoIPSheet` Table selection → `fill()` | UI render |
| 142 | Save | Implemented | `AutoIPSheet.save` (confirmed), `AutoIP.savePacket` (bytes 16–17 = 00 00) | `LANTests.testSavePacketLayout` |
| 143 | DHCP checkbox | Implemented | `AutoIPSheet` (DHCP toggle disables the address fields) | `LANTests.testSavePacketLayout` |
| 144 | (hidden) Test Print | Implemented | Exposed: `AutoIPSheet.testPrint`, `AutoIP.testPrintText` | `LANTests.testTestPrintText` |
| 145 | Top blank removal apply | Implemented | `PaperSavingSheet`, `POSCommand.paperSaving(.topBlank, …)` | `DialogCommandTests.testPaperSaving` |
| 146 | Middle blank compression apply | Implemented | `PaperSavingSheet`, `POSCommand.paperSaving` | `DialogCommandTests.testPaperSaving` |
| 147 | Line-space compression apply | Implemented | `PaperSavingSheet`, `POSCommand.paperSaving` | `DialogCommandTests.testPaperSaving` |
| 148 | Barcode-height compression apply | Implemented | `PaperSavingSheet`, `POSCommand.paperSaving` | `DialogCommandTests.testPaperSaving` |
| 149 | Queuing Set | Implemented | `QueuingSheet`, `QueuingTicket.setCommand` | `DialogCommandTests.testQueuingTicket` |
| 150 | Queuing off | Implemented | `QueuingSheet`, `QueuingTicket.offCommand` | `DialogCommandTests.testQueuingTicket` |
| 151 | ComSet OK | Implemented | `PortSettingsSheet` OK → `POSSettings` [Mac] keys | `SettingsAndFlowTests.testSerialConfiguration`<br>`SettingsAndFlowTests.testRoundTripPreservesOriginalLines` |
| 152 | ComSet Cancel | Implemented | `PortSettingsSheet` Cancel (draft discarded) | UI render |
| 153 | Monitor IP Default | Implemented | `PortSettingsSheet` (Monitor the Printer IP), `POSSettings.effectiveMonitorIP` | `SettingsAndFlowTests.testDefaultsAndFiles` |
| 154 | Lock serial settings | Implemented | `PortSettingsSheet` (Lock disables the serial pickers), `POSSettings` LockSerial | UI render |
| 155 | Choose printer … | Implemented | `DriverTestSheet` queue picker, `SpoolerPrinting.queues`, `DriverTest.defaultQueue` | `SettingsAndFlowTests.testDriverTestText` |
| 156 | Printer (print dialog + test) | Implemented | `DriverTestSheet.printWithDialog` (`NSPrintOperation`) | `SettingsAndFlowTests.testDriverTestText` |
| 157 | Driver print test | Implemented | `DriverTestSheet.submit` (`SpoolerPrinting.text` to the CUPS queue) | `SettingsAndFlowTests.testDriverTestText` |
| 158 | About OK | Implemented | Standard About panel | UI (system) |
| 159 | Enter key (IDOK) in Net Settings | Implemented | `NetSettingsSheet` fields are bound live to `POSSettings`; Done (⎋) closes | UI render |
