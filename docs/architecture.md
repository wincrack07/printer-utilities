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
search and Driver Print (CUPS) never touch the selected port and are not gated; each is
listed under [Write paths](#write-paths).

## The destination is fixed when work is accepted

Every write to a printer is a `PrinterOperation`
(`Sources/PrinterUtilitiesModel/Operations.swift:136`). It is built when the button is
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
- **One check, at every write.** `PrinterDispatch.admit(_:)` (`Operations.swift:502`)
  refuses when the operation comes from another dispatch (each `PrinterDispatch` has its own
  identity and stamps it on every operation it accepts), the task was cancelled, the window
  closed since acceptance, a physical endpoint it writes to is quarantined or was since it
  was accepted (see [Quarantine](#quarantine)), any accepted slot now resolves to something
  else, or (Home's
  composite writes) a settings group changed since the reading its bytes were built from
  (see [home.md](home.md#values-written-whole)). For a
  bootloader it lists the bootloaders and requires exactly one, with the recorded registry
  entry. It runs before every open, write and exchange, and again after every wait that
  precedes a write (opening a port, a probe reply, a pause between steps), except inside a
  frame (see [Frames](#frames)). The transport is never resolved again.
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
- **Teardown.** Closing the window first closes the gate, calls
  `PrinterDispatch.beginClosing()`, which starts a new window session, and signals every
  long-lived operation to stop (AutoSend, G80's timers and action, Net Monitor, Ping), all
  synchronously and before anything is awaited. Every operation accepted before, wherever
  it waits (the gate, the POS FIFO, a pause between steps, a timer, a port being opened, the
  console), is refused at its next check. Then `AppModel.shutdown()` awaits AutoSend, G80
  (including a firmware update or a frame that started), Net Monitor and the console, then
  every frame still being written, closes the POS link's idle port, and only then stops USB
  discovery. The window's open and close run as one serial sequence.
- **Quitting.** `AppDelegate` answers “later” and calls `AppModel.prepareToQuit()`: the same
  synchronous refusal as closing the window, then the whole `shutdown()` above, and only
  when it returned (every frame written, G80's session and the POS port closed) does it let
  AppKit quit. A frame drains the serial driver before it succeeds (see [Frames](#frames));
  a serial port's close runs `tcdrain` again for other output, up to its limit. Quitting is
  final: the first `prepareToQuit()` latches `PrinterDispatch.terminate()` before anything
  else, `windowOpened()` does nothing afterwards, a window-open step queued before the quit
  rechecks the latch when it runs and does nothing, `reopen()` cannot clear it, and `admit`
  refuses everything once it is set. A second quit request waits for the first.
- **Nothing changes the destination under work.** `AppModel.targetLocked` still refuses bar
  changes, imports and Port Settings while work holds or waits for the gate; the check
  covers whatever gets past it.

## Frames

A write is one or more steps. Admission is checked before each step and after each wait
before it, so closing the window or a change of printer stops work between steps. A step
never stops halfway.

Some sequences are one protocol frame: the printer expects the rest once the first part
arrives, and a stop in the middle leaves it waiting for data (it may read the next commands
as image data) or storing a broken image. A frame is checked before its first step, and the
probe and the wait before it stay cancellable. Once its first byte may have left, the rest
runs in a task of its own that cancellation does not reach: every byte, its pauses and, over
the network, the connection each later step opens. Cancel, closing the window and quitting
wait for it; G80's footer says “Finishing the transfer…” and hides Cancel, and stopping a
timed send or AutoSend during one says the same (`PrinterDispatch.framesRunning`,
`framesEnded()`). A transport error or the write deadline still stops it, and the message
gives the bytes sent of the total, or says the delivery is unknown, and asks to switch the
printer off and on (`FrameInterrupted`). Such a failure is always reported, also after Stop
or Cancel.

A frame succeeds only when every byte was written and, where the transport buffers, drained:
`ChannelIO.write` runs the channel's `drain` within the frame's own deadline before it
returns (serial: `tcdrain` on a helper thread, owned by the channel: a drain that timed out
leaves its helper for the close to reuse, so no second `tcdrain` runs on the descriptor, and
the descriptor is closed only after the helper returned). USB writes complete when the device took the
transfer; TCP's `contentProcessed` means the network stack took the bytes, which is the most
the app can observe.

What is a frame is decided where the bytes reach a port, not by the button that built them:
`POSLink.send` (every POS write) and `AdmittedTransport.write` (every G80 write and console
write) treat any write whose bytes hold an NV definition or erasure as a frame
(`NVDefinition.found(in:)` in PrinterKit): `FS q` anywhere, or the complete header of
`GS ( L` / `GS 8 L` with m = 48 and function 65–68 (delete or define NV graphics) or 83–84
(define download graphics). Image data that happens to contain those bytes is shielded too;
nothing is ever changed, only protected from cancellation. An `AdmittedTransport` closed
while a frame is being written (the console's disconnect) waits for it first.

### Quarantine

**The rule.** When a frame ends in any way other than every byte confirmed and drained, the
physical endpoint it was written to is quarantined. That covers `FrameInterrupted` with a
count, a first write that failed (its delivery is unknown, never “0 bytes”), a drain that did
not finish, and a firmware transfer that failed once a report was handed to the transport
(`Updater.reportsHandedOver`; a Cancel before that quarantines nothing). While any quarantine
is active, nothing is sent to any printer: the app cannot tell whether a USB printer and a
network address are the same machine. A write to the quarantined printer is refused with
`OperationRefused.restartNeeded` (“The last transfer to this printer stopped partway. Switch
it off and on first.”), any other with `anotherRestartNeeded` (“POS-80 · USB 01100000 needs a
restart first. Nothing was sent.”). Both are refused when the operation is accepted, and again
in `admit`. When a quarantine is recorded, G80's monitor and timed send and Net Monitor stop
at once; AutoSend is refused at its next tick; none of them starts while one is active. Ping
writes to no printer. Every operation accepted before the interruption is refused for good
(`OperationRefused.startAgain`: “The printer was restarted after this was started. Start it
again.”): acknowledging the restart does not revive queued work, AutoSend, a timer or an open
confirmation; the user starts them again.

It lives in one place: `PrinterDispatch.frameInterrupted(_:)` records it (from
`AdmittedTransport.write` and `POSLink.send` for any frame failure, and from `Model.flash`)
before the next queued call runs, and `checkQuarantine`, called by `admit(_:)` and by the
acceptance of every operation, enforces it. Each operation records its physical endpoints and
the interruption count when it is accepted (`PrinterOperation.endpoints`, `epoch`). A workflow
whose later stages are accepted later takes the count captured when the user accepted it:
Driver Print captures it at the click, before it resolves the default queue, and Home's new
address is verified under the count of the confirmation, whose write already covers the new
address (`acceptSelected(covers:)`).

Quarantines are kept in the app's defaults as soon as one is recorded or acknowledged: the
endpoint's key and name and, for USB, the vendor, product and serial number and the location.
A relaunch restores them before any work is admitted.

A physical endpoint is the USB location (a printer and its bootloader at the same port share
it), the network host (every port, so Net Monitor on 4000 too), or the serial path. The
console's writes count for the printer the console is pinned to, not its connection ID. An
Auto Set IP Save may reach any network printer and Driver Print's queue (the direct job and
the print dialog) any printer. A bootloader without a USB location is never flashed, and is
never keyed by location 0. The network boundary takes numeric IPv4 in canonical form only
(`PrinterDispatch.make`): a host name or another spelling is refused before anything opens.

The connection bar names a quarantined endpoint (**Switch POS-80 · USB 01100000 off and
on**) with its own **Restarted** (`AppModel.acknowledgeRestart(_:)`); several fold into one
compact list, one **Restarted** each, and acknowledging one never releases another. A USB
quarantine is left out of the bar and of the rule while its port holds a device proven to be
another one (another vendor ID, product ID or serial number, each only where both devices
report it; a value reported as 0 or missing proves nothing) and its own printer is not seen
anywhere. It is kept: it applies again when that printer, or a device not proven to be another
one, is back at the port, or, known by its serial number, at any port. Re-attaching a powered
printer proves no restart. A network address stays quarantined until acknowledged, since a
device that took the same address cannot be told apart.

A write that merely contains `1C 71` (raster data, say) is treated as a frame: it runs to the
end, and a failure of it quarantines its printer. Telling a real definition at a command
boundary from image data would need a full command parser, so the app stays on the safe side.

**Deadlines.** A POS step has 30 s; over serial at least its bytes at the line rate plus 10 s
(`POSLink.serialDeadline`). A G80 write, and every other write through `AdmittedTransport`
(the hex console's included), has 10 s plus its bytes at the link's speed: serial
ports below 9600 baud (the bar offers 1200, 2400 and 4800) use their own rate, baud over the
bits of one character (`Session.bytesPerSecond(serial:)`), and every other link assumes 9600
baud, about 900 bytes a second (`Session.writeDeadline`). A G80 write is at most what that
speed sends in 30 minutes (`Session.largestWrite(bytesPerSecond:)`: 1 611 000 bytes at 9600
baud and faster, 214 800 at 1200); a larger one is refused before the port is opened with
“Too large to send in one transfer”. So no G80 frame, and no quit waiting for one, lasts more
than 30 minutes. The console refuses such a write before it touches its connection, and
`AdmittedTransport` before anything is checked or written. The bytes of every accepted write
are unchanged.

| Sequence | Kind |
| --- | --- |
| POS NV logo `FS q` (one logo, or `1C 71 n` and each image), `GS 8 L` definition, and the NV erasures (`FS q` blank logo, `GS ( L` clear one and clear all) | one frame (`POSStep.frame`, `POSStep.continues`, `POSTestCore/Logos.swift`; run by `POSLink.send`) |
| G80 logo download (`G80.logos`, one write) | one frame (`Session.send(_:frame:)`, `WriteOptions.frame`; `AdmittedTransport` runs it in its own task after the check) |
| G80 Erase logos (`G80.clearLogo`, a 15-byte `FS q` of one blank logo) | one frame: recognised by `AdmittedTransport` from its bytes |
| Any other write holding an NV definition or erasure: POS free-form and console sends, G80's editor (Send, timed send), the hex console, a file sent as bytes | one frame per write that holds it (`NVDefinition`); a definition split across two separate writes cannot be recognised and is not shielded |
| G80 firmware transfer (`Updater` over HID) | one frame: admitted once in `firmwareTransport`; Cancel only before the first HID write (`flashCancellable`), then nothing cancels it; closing the window and quitting are refused, and `AppModel.shutdown()` waits for it; a failure quarantines only once a report was handed to the transport |
| POS print copies, QR (four commands), `FS p` / `GS L` print + feed + cut, sample + cut, the two sensitivity settings, Home's sample job | independent steps |
| G80 setters, cuts, the three factory-default stages, interface-test probes, Home's address (two setters) | independent packets |
| G80 timed send ticks, monitor polls, AutoSend sends, Net Monitor polls | independent: each is checked before it is sent; a timed send also right before its write |

A stop after some steps went is reported as partial, with the count: “2 of 5 steps sent,
then it stopped.” (`PartialSend`), also when the window closed. It is never reported as
success or as “Nothing was sent.” A repeating operation that stops (AutoSend, timed send,
also by its Stop button) says how many sends completed.

## Credentials in the traffic log

An operation is marked sensitive when its bytes hold a password or key: POS Wi-Fi Set, Set
All, Bluetooth (PIN and user command), and a free-form Wi-Fi command whose confirmation
masks something. For these the log shows the length and “bytes not shown: they hold a
password or key” instead of the bytes, on a new port and on a reused held one. G80's Wi-Fi
password write keeps its own protection: it is never logged.

A free-form Wi-Fi command shows its arguments only when it is a strictly parsed public
format: a bare `AT` command or query, `AT+SIP=0` or `AT+SIP=1,<IPv4>`, and
`AT+LAP=<ssid>,<key>,<IPv4>`, whose key is masked and whose quoted SSID may hold commas.
Anything else shows only its command name (`AT+PASS ••••••••`), or only the mask when it has
none, in the confirmation and the log (`POSAppModel.redacted(wifiCommand:)`).

## The console

The hex console writes only to the connection it opened. If the bar moves to another
printer while it is connected, it stays on its printer, and the bar says so in orange
(“Console: POS-80 A”); confirmations name the console's printer. Each write needs a permit
for exactly its bytes on exactly that connection.

## Write paths

Every function that can cause bytes to leave the app toward a printer or the network, and
what guards it. File references are to `Sources/` unless they start with `Apps/`. Every
`admit` also applies the [quarantine](#quarantine).

| Writer | Sends | Printer payload | Guard |
| --- | --- | --- | --- |
| `PrinterDispatch.transport(for:at:)` (`PrinterUtilitiesModel/Operations.swift`) | G80 actions, probes, timers | yes | `AdmittedTransport` runs `admit` on every open, write and exchange; a frame write (marked, or holding an NV definition) then runs to the end in its own task |
| `PrinterDispatch.sendPOS(_:)` → `POSLink.send(_:to:)` (`POSTestCore/POSLink.swift`) | every POS command, Set New IP, New ID, Test Print, AutoSend, Home's POS jobs | yes | `admit` before each step and again after the port is opened, except inside a frame (marked, or holding an NV definition) |
| `PrinterDispatch.firmwareTransport(_:)` (`:806`) | firmware image over HID | yes | `admit` once before the `HIDTransport` is made; refused for a bootloader without a USB location; the transfer is one frame, and a failure once a report was handed to the transport quarantines the USB location |
| `PrinterDispatch.connectConsole(_:on:)` (`:819`) | nothing until a write | no | `admit`, then an admitted transport bound to the connection |
| `PrinterDispatch.writeConsole(_:on:)` (`:832`) | console bytes | yes | `admit` (quarantine checked for the printer the console is pinned to), the 30-minute size cap at the link's speed, then the permit for exactly those bytes on that connection |
| `PrinterDispatch.sendDatagram(_:)` (`:854`) | Auto Set IP Save (UDP broadcast, port 9000) | yes: one device applies it by MAC | `admit`; refused if the interface captured at the click is gone |
| `PrinterDispatch.printDriver(_:)` (`:867`) | Driver Print's direct test page to one macOS print queue | yes, through the driver | `admit` before and after listing queues; the queue chosen at the click, or the default resolved then, under the interruption count of the click; refused if missing, never another queue |
| `PrinterDispatch.showPrintDialog(_:)` (`:883`) | Driver Print's “Printer…”: the system print dialog (`DriverSpooler.dialog`) | yes, through the driver | accepted at the click, `admit` immediately before the dialog runs; the user picks and confirms the queue in the dialog |
| `PrinterDispatch.monitorFactory(_:)` (`:893`) | Net Monitor polls (TCP 4000) | status queries | a new admitted transport per reconnect; a refusal ends the monitor; stopped when a quarantine is recorded |
| `PrinterDispatch.connectTest(host:timeout:)` (`:902`) | TCP connect test | no: opens and closes | canonical address only |
| `AutoIP.search` from `AutoIPModel.search()` and Home's Find | UDP broadcast search, port 9000 | no: asks devices to answer | the chosen interface, captured at the click; refused if gone; no printer state |
| `PingModel.start(host:)` (`PrinterUtilitiesModel/PingModel.swift:15`) | ICMP echo | no | stopped when the window closes |
| `PrinterShell` / `HexConsole` in PrinterKitUI (`PrinterKitUI/Console.swift:188`) | console bytes on its own connection | yes | not used by the app; the standalone shell's own connection bar |

Callers: G80 `Model.session(_:at:)` and `Model.link(_:at:)`
(`PrinterUtilitiesModel/G80Model.swift:434`) for every action, the interface test's probes
and both timers (`timerLoop`, `:988`, which checks the monitor's operation before each poll
and the timed send's own operation before each send, sharing one connection); `Model.flash`
(`:660`); `POSAppModel.attempt(_:)` (`PrinterUtilitiesModel/POSModel.swift:208`) for every
POS command, Set New IP, New ID and Test Print, and AutoSend with one operation for its
whole run; `POSAppModel.autoIPSave` (`:703`); `POSAppModel.driverPrint` (`:744`);
`POSAppModel.printWithDialog` (`:763`);
`NetMonitorModel.start` (`PrinterUtilitiesModel/NetMonitorModel.swift:27`);
`AppModel.connectConsole()` and `runConsole(_:)` (`PrinterUtilitiesModel/AppModel.swift:544`,
`:598`).

Every network target is built from the validated, canonical address (`IPv4Octets`), never
from the text as typed; `PrinterDispatch.make` refuses any other host.

Home adds no writer. Its G80 jobs are `G80Command.labeled` (packets from an existing
builder, plus the confirmation's value), `G80Command.readFields` and
`G80Command.verifyAddress` (the IP read at a new address before the bar follows), run by
`Model.outcome(of:)`, which reaches `Model.session(_:at:)` like every other G80 action. Its
POS jobs are `POSPayload`s run by `POSAppModel.attempt(_:)`. Check connection, and the check
of a POS printer's new address, call `connectTest`; Find calls `AutoIP.search` from the interface chosen in Local IP, as Auto Set
IP's Search does.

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
