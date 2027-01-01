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

The sidebar switches between G80 Utility and POS Printer Test. A toolbar segmented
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
copies both into the `PrinterConnection` that G80 and the console read, and into the POS
link's target. A change of the POS settings (an import, Port Settings) is applied in one
direction: the bar follows it without writing back into the settings, and the committed
settings are copied once (`POSAppModel.settingsCommitted`).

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

- **Each POS command carries its destination.** `POSAppModel.request()` resolves the
  target when a command is accepted and records the generation of the shared printer
  selection (`POSLink.targetGeneration`, advanced on the main actor whenever the selection
  changes). When the request's turn comes, `POSLink` compares the generation under its
  queue and refuses a stale request with `POSLinkError.staleTarget`: nothing is opened or
  sent, and the status line says the printer changed. AutoSend keeps one request for its
  whole run, so a change stops it with that message.
- **Nothing changes the destination under work.** `AppModel.targetLocked` is true while
  any action, queued POS send, AutoSend, timer, flash or console holds or waits for the
  gate. The bar (`setKind`, `selectUSB`, `updateSettings`), File › Import Printer.ini and
  Port Settings are refused meanwhile.
- **USB follows the live selection only.** The POS USB target comes from the shared
  choice, not from `[Mac] USBLocation`. Importing a Printer.ini applies its USB location
  through `USBAutoDetect.select` only if that printer is connected; otherwise the current
  choice stays and the status says so.
- **“Any printer” is resolved, then pinned.** The choice (the original's Random USB)
  resolves to the first listed printer when work is accepted, not when the gate admits it:
  every G80 action, the interface test with its feed/cut, restart and both timers record
  the concrete attach synchronously and refuse if it is gone when their turn comes. POS requests, AutoSend, G80
  actions and timers, and the console all open that printer by port, interface and attach (USB
  session ID, or the registry entry ID when the device reports none), so another device attached on the same port is refused. A printer
  with neither ID resolves to nothing and is never used automatically. If the pinned
  attach leaves, AutoSend, G80's timers and the console stop with a message.
- **The console holds its lease for its whole connection.** `PrinterConnection` moves
  through idle, opening, connected and closing with a generation. `AppModel.connectConsole()`
  takes the lease before the open starts; `disconnectConsole()` (idempotent, also used for
  window cleanup and unplug) cancels and awaits an open still in flight, closes a transport
  whose open returns late, and releases the lease only after that. `PrinterConnection`
  refuses to open or write unless the console's lease is live.
- **What was read belongs to one printer.** `AppModel` gives G80 a key per interface: the
  resolved USB attach (ID, session and registry entry), the IP, the serial port and line settings. When the
  effective key changes, `Model.destinationMayHaveChanged()` clears the read flag, identity,
  status and counters, and each interface's light when its own key changes. It also clears the form values read from the previous printer
  (`Model.sources` records, per field, the printer it was read from or a loaded profile).
  Write selected sends only fields whose source is the current printer or a profile, with
  the values and key fixed when clicked and checked again after the gate admits it.
  `AppModel.destinationName` is put in the environment as `printerDestination`, so every
  `ConfirmedPrinterButton` in both tools names the printer (a USB printer with its serial
  number, or its location when it has none). When a confirmation opens it takes an
  immutable `PrinterOperation`: the values shown, the destination name and the
  `AppModel.destinationPin()` (`printerDestinationPin` in the environment). The confirmed
  action runs with that pin in `PrinterDestinationPin.current`; POS requests and G80
  actions use it instead of the live bar, so a change of printer while the alert is open
  refuses the command. Set New IP, New ID, Auto Set IP's Save, the firmware flash and the
  console's Send build their whole operation when the alert opens.
- **Closing the window stops everything that uses a printer.** First, synchronously, the
  gate is closed (`PortGate.close()`: new requests are refused and waiting ones dropped) and
  the POS selection generation advances, so no queued or accepted POS command is sent during
  teardown. Then `AppModel.shutdown()` stops
  AutoSend, cancels G80's timers and running action, stops Net Monitor and the console,
  awaits each of them and the work already admitted, closes the POS link's idle port, and only then stops USB discovery,
  which unplug detection needed until that point. Reopening the window starts discovery
  again. The window's open and close (`windowOpened()`, `windowClosed()`) run as one serial
  sequence, so a quick close and reopen starts discovery only after the close has finished.
- **Temporary destinations queue too.** Auto Set IP's Test Print and Set New IP / New ID
  over the admin port use `POSLink.sendOnce(_:to:)`, which waits in the same queue, so they
  never land inside a multi-step transfer.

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
  USB console connection. The POS link loses its target. Nothing is sent.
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
