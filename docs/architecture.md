# Architecture

## Targets

| Target | Kind | Contents |
| --- | --- | --- |
| `PrinterUtilities` (Xcode, `project.yml`) | macOS app `io.clau.printer.utilities`, product “Printer Utilities” | `Apps/PrinterUtilities`: window, sidebar, connection bar, console, launch flags; `G80/` and `POS/` views |
| `PrinterKit` | library | Transports (USB printer class, HID, serial, TCP, UDP, CUPS), codecs, ESC/POS, imaging, traffic log |
| `PrinterKitUI` | library | `PrinterConnection`, `HexConsole`, `TrafficLogView`, `IPv4Field`, `ConfirmedPrinterButton` |
| `G80Core` | library | G80 protocol, `Session` (probe before action), parameters, firmware updater |
| `POSTestCore` | library | POS commands, `POSLink` (FIFO send queue, idle close), Printer.ini, LAN tools |
| `UtilitiesCore` | library | `PortGate`, `USBAutoDetect`, `ToolSuggestion` |
| `PrinterUtilitiesModel` | library | The app's models: `AppModel`, `POSAppModel`, G80's `Model`, `NetMonitorModel`, status texts. Views stay in the app. `AppEnvironment` injects transports and discovery |

Tests: `PrinterKitTests`, `G80CoreTests`, `POSTestCoreTests`, `UtilitiesCoreTests` and
`PrinterUtilitiesModelTests`, which drive the real `AppModel` and both tool models with
fake transports (no device is opened).
`make apps` builds only `build/Printer Utilities.app`: universal, ad-hoc signed, without get-task-allow, checked with `codesign` and `lipo`.

## One window

The sidebar holds Home and, under Advanced, G80 Utility and POS Printer Test. The app opens
on Home unless `-tool` names a tool; View › Home (⌘0) returns to it. Home is refused while a
firmware flash pins G80 Utility. Home's views are in `Apps/PrinterUtilities/Home`, its
model (`HomeModel`, owned by `AppModel.home`) and its job-to-command map (`HomeJobs.swift`)
in `Sources/PrinterUtilitiesModel/Home`; [home.md](home.md) lists what each card sends.

Between G80 Utility and POS Printer Test, a toolbar segmented
control was tried first: at the existing window widths it pushed G80's six tabs into the
toolbar's overflow menu. The sidebar keeps every tab visible. Above the tool sits the one connection bar
(`SharedConnectionBar`): USB, Serial or Network; the USB printer picker (product,
manufacturer, serial number), or serial port, baud and flow control, or printer IP; refresh;
the current long operation or last detection event; the console switch. The shared hex
console (`HexConsole` on the app's `PrinterConnection`) opens below either tool. POS's
Advanced and Net Monitor stay separate windows; every sheet is unchanged.

Tool-only options stay in their tool: printer type, Port Settings and the network tools in
POS Printer Test; the interface test checkboxes, identity, encoding and restart in G80
Utility.

`AppModel` owns one `TrafficLog`, one `PortGate`, one `PrinterConnection`, the
`USBAutoDetect` model and both tool models. `USBAutoDetect` owns the connection type and the
USB choice. Printer.ini owns serial port, baud, flow control and printer IP. `AppModel`
copies both into the `PrinterConnection` the bar and the console display; the dispatch
reads the live selection through `AppModel.resolve(_:)` only when it accepts or checks an
operation. A change of the POS settings (an import, Port Settings) is applied in one
direction: the bar follows it without writing back into the settings, and the committed
settings are copied once (`POSAppModel.settingsCommitted`).

Settings (⌘,) has one choice, Language: System, English or Español
(`LanguagePreference`). It writes the app's own `AppleLanguages`, which macOS reads at
launch, so the change needs a relaunch; Settings offers a Relaunch button, disabled while a
flash runs.

Launch flags, read from the argument domain only and never saved: `-tool g80|pos`,
`-tab 0…5`, `-console YES`, `-POSOpenSheet name`, `-POSOpenWindow advanced|netmonitor`,
`-settingsFile path` (a scratch Printer.ini for screenshots). None sends bytes, and a sheet
opened by `-POSOpenSheet` starts no network or printer I/O by itself: Ping waits for Start
(`POSAppModel.openedByLaunchFlag`).

## The connection gate

Both tools talk to the selected printer through one `PortGate` (`Sources/UtilitiesCore/PortGate.swift`).
G80's `Model.run`, interface test and restart, POS's `send`, Set New IP, New ID and Auto
Set IP's Test Print all call `gate.run(owner)`. Long operations take a lease with
`gate.begin`: G80's status monitor and timed send (one lease for the shared timer loop),
G80's firmware flash, POS AutoSend and a connected hex console.

The rule:

1. **Long operations exclude the other tool.** While one owner holds a lease, every request
   from another owner is refused immediately with `GateBusyError`, before anything is
   opened or sent. G80 shows it in its footer notice, POS in its status line, and the
   connection bar shows the running operation. The owner's own requests still run, so POS
   sheets can send during POS AutoSend, as in the original.
2. **Short operations queue.** A G80 action and a POS send never overlap: the later one
   waits, first come first served, and its tool shows “Waiting for …”. Each tool keeps
   serializing its own work (G80 allows one action at a time; `POSLink` is a FIFO).
3. **The port follows its last user.** G80 keeps its protocol: each action opens the port,
   probes, acts and closes (timers keep it open between ticks under their lease). POS keeps
   its protocol: USB and serial stay open between sends and close after 5 idle seconds; NET
   connects per write. Before another owner's work starts, the gate runs the previous
   owner's release handler. POS's handler closes the port `POSLink` holds open, so a G80
   action never finds the USB interface or serial port taken by its own app. G80 needs no
   handler because it closes after each action.

Switching tools does nothing to connections: no port is opened, closed or probed until the
other tool actually sends. Net Monitor (admin port 4000), Ping, Connect test, Auto Set IP
search and Driver Print (CUPS) never touch the selected port and are not gated.

## The destination is fixed when work is accepted

Every write to a printer is a `PrinterOperation`
(`Sources/PrinterUtilitiesModel/Operations.swift:116`). It is built when the button is
clicked, or when its confirmation opens, and never changes. It holds:

- the destination its transport opens (`PrinterDestination`: one USB attach, host and port,
  serial port with line settings, one bootloader registry entry, the console's connection,
  or a datagram host);
- what that destination was accepted under (`accepted`: each `PrinterSlot` it depends on,
  with its `PrinterAddress` then) and the window session;
- the exact bytes, or the fully resolved arguments (`PrinterCommand`: a `POSPayload`, a
  `G80Command`, the firmware image, the Auto Set IP packet);
- how the reply is handled (`reply`: G80 reads are published only while the bar still
  resolves to the operation's `DestinationKey`);
- the summary its confirmation shows (`detail`), built from the same arguments as the bytes,
  with credentials redacted.

Only `PrinterDispatch` creates operations (`PrinterOperation.init` is `fileprivate`), and
only from the live selection or an explicit typed destination:

- **Stable identity.** A USB slot resolves to one attach (location, interface, session ID,
  registry entry). Listing the same attach again gives an equal value, so the operation
  stays valid; another attach, host, port or line setting does not. Under “Any printer”
  the choice resolves when the operation is accepted, so a printer that attaches later and
  sorts first makes the operation stale. A printer with neither a session nor a registry ID
  is never routed automatically.
- **One check.** `PrinterDispatch.admit(_:)` (`Operations.swift:352`) refuses when the
  task was cancelled, the window closed since acceptance, or any accepted slot now resolves
  to something else. For a bootloader it lists the bootloaders and requires exactly one,
  with the recorded registry entry. It runs after gate admission and immediately before the
  transport is opened or written; the transport is never resolved again.
- **Attribution.** Every G80 value read from a printer (form fields and their
  `FieldSource`, identity, model, Wi-Fi name and password, status, counters, interface
  lights) is published only if the operation's key is still the bar's.
  `AppModel.destinationChanged()` runs synchronously on every change of the bar
  (`USBAutoDetect.didChange`, settings, window) and calls
  `Model.destinationMayHaveChanged()`, which clears all of them when the key changes. Write
  selected sends only fields whose source is the current printer or a loaded profile.
- **Confirmations.** `ConfirmedPrinterButton` and `HexConsole` take a `prepare` closure
  that returns the operation when the alert opens, and a `perform` that runs exactly that
  operation. The alert shows its `destinationName` and `detail`. The subnet alert of Set New
  IP carries its operation (`presenting:`), so Send Anyway sends what was confirmed.
- **Teardown.** Closing the window first closes the gate and calls
  `PrinterDispatch.beginClosing()`, which starts a new window session. Every operation
  accepted before, wherever it waits (the gate, the POS FIFO, a timer, the console), is
  refused at its check. Then `AppModel.shutdown()` stops AutoSend, G80's timers and action,
  Net Monitor and the console, awaits them, closes the POS link's idle port, and only then
  stops USB discovery. The window's open and close run as one serial sequence.
- **Nothing changes the destination under work.** `AppModel.targetLocked` still refuses bar
  changes, imports and Port Settings while work holds or waits for the gate; the check
  covers whatever gets past it.

## Write paths

Every function that can cause bytes to reach a printer, and how it is reached. File
references are to `Sources/`.

| Writer | Takes | Check |
| --- | --- | --- |
| `PrinterDispatch.transport(for:at:)` (`PrinterUtilitiesModel/Operations.swift:373`) | an operation; `at:` must be its destination or one of its probes | `AdmittedTransport.open()` (`:589`) runs `admit` on every open, then creates the port |
| `PrinterDispatch.sendPOS(_:)` (`:433`) → `POSLink.send(_:to:)` (`POSTestCore/POSLink.swift:147`) | a `.pos` operation | `POSRequest.admit` at the request's queue turn (`POSLink.swift:155`), before the held port is reused or a new one opened |
| `PrinterDispatch.firmwareTransport(_:)` (`:458`) | a `.firmware` operation for one bootloader registry entry | `admit` before the `HIDTransport` for that entry is made |
| `PrinterDispatch.connectConsole(_:on:)` (`:471`) | a `.consoleConnect` operation | `admit`, then an admitted transport whose writes need a permit |
| `PrinterDispatch.writeConsole(_:on:)` (`:478`) | a `.consoleWrite` operation for the open connection | `admit`, then the permit for exactly those bytes |
| `PrinterDispatch.sendDatagram(_:exchange:)` (`:495`) | an `.autoIPSave` operation | `admit` before `AutoIP.save` |
| `PrinterDispatch.monitorFactory(_:)` (`:506`) | a `.netMonitor` operation | a new admitted transport per reconnect |
| `PrinterDispatch.connectTest(host:timeout:)` (`:514`) | a typed host | writes nothing: opens and closes TCP |

Callers: G80 `Model.session(_:at:)` (`PrinterUtilitiesModel/G80Model.swift:383`) for every
action, the interface test's probes and both timers (`timerLoop`, `:882`; `Session` opens
per transaction, so each tick is checked); `Model.flash` (`:599`); `POSAppModel.attempt(_:)`
(`PrinterUtilitiesModel/POSModel.swift:204`), called by `run(_:)` for every POS command, Set
New IP, New ID and Test Print; AutoSend with one operation for its whole run (`:346`);
`POSAppModel.autoIPSave` (`:539`); `NetMonitorModel.start`
(`PrinterUtilitiesModel/NetMonitorModel.swift:47`); `AppModel.connectConsole()` and
`runConsole(_:)` (`PrinterUtilitiesModel/AppModel.swift:516`, `:541`).

Home adds no writer. Its G80 jobs are `G80Command.labeled` (packets from an existing
builder, plus the confirmation's value) and `G80Command.readFields`, run by
`Model.outcome(of:)`, which reaches `Model.session(_:at:)` like every other G80 action. Its
POS jobs are `POSPayload`s run by `POSAppModel.attempt(_:)`. Check connection calls
`connectTest`; Find calls `AutoIP.search`, as Auto Set IP's Search does.

Nothing else can write with live state:

- `PrinterDispatch` keeps the POS link and both transport factories `private`; `AppModel`
  stores no factory.
- `POSLink`'s `init`, `send`, `close` and `POSRequest`, `AutoIP.save`, G80Core's
  `Session.init` and `Updater.init`, and `PrinterConnection.connect(_:)` and
  `write(_:connection:)` are `package`: the app target cannot reach them. The console's
  transport also refuses any write without the dispatch's permit.
- PrinterKit's system transports stay `public` for discovery and the standalone shell; in
  the app they are constructed only in the dispatch's factories and `hidTransport`.
- PrinterKitUI's `ConnectionBar` and the `ConsoleWrite` form of `HexConsole` serve the
  standalone `PrinterShell`; the app uses neither. On the app's connection, `authorize`
  refuses an open without the console's lease, and the dispatch's transport refuses a write
  without its permit.

## USB auto-detection

`AppModel.monitor()` lists serial ports once and feeds `USBPrinterTransport.devices()` (the
initial snapshot, then one per IOKit arrival or removal) into `USBAutoDetect.apply`. The
model has no transport: detection reads registry descriptors and never opens or writes.
A `UtilitiesCoreTests` case drives it through the POS link with a counting factory and an
empty traffic log to show it.

- **Launch.** With one printer present it is selected. With several, the one with the
  highest USB `sessionID` (most recently attached) is selected when every printer reports
  one, otherwise the first. Selecting switches the connection type to USB.
- **Plug in.** A new printer is selected and the type switches to USB. While an operation
  is running (gate busy, a tool busy, a timer, AutoSend or the console) it is only listed.
- **Unplug.** If the selected printer goes, the selection is cleared, a status message
  names it, and work that used it stops: G80's monitor and timed send, POS AutoSend and a
  USB console connection. Every operation accepted for it is refused at its check, and the
  port POS held open for it is closed. Nothing is sent.
- **Come back.** The same printer (same serial number, or same IDs and port when it has
  none) is selected again.
- **Tool suggestion.** Each automatic selection shows the tool `ToolSuggestion.tool(for:)`
  picks, unless the user chose a tool in this session (sidebar, menus or `-tool`) or an
  operation is running. The rule is: a manufacturer string containing “Gainscha” or a
  product string with “G80” as a separate token means G80 Utility (strong matches). Vendor
  ID 28E9 (GigaDevice, maker of the G80's GD32 controller and the VID of its bootloader,
  28E9:028B) is a weak match: it means G80 Utility only when the device reports neither a
  product nor a manufacturer string. Everything else means POS Printer Test. Neither the
  specification nor the decompiled original names a normal-mode G80 VID/PID, so strings are
  the main evidence.
- Serial ports and network printers are never selected automatically.
- If the macOS printing system holds the interface, opening fails with PrinterKit's
  `deviceBusy`; its `userMessage` adds the remedy and both tools show it.

## Firmware flash

`Model.flash` sets `flashing` synchronously when the confirmation is accepted, before the
flash waits for the gate. From then until it ends: quitting and closing the window are
refused with an alert (`AppDelegate`, `WindowCloseGuard`), the sidebar stays on G80 Utility,
`AppModel.selectTab` and the G80 Utility menu's ⌘1–⌘6 keep the Firmware tab, and the flash's
lease refuses every POS request. Cancel works only until the first HID write
(`flashCancellable`).
