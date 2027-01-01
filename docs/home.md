# Home

Home is the first screen. It shows the selected printer and one card per job. G80 Utility
and POS Printer Test are unchanged and sit under **Advanced** in the sidebar.

![Home](screenshots/app/en/home.png)

Views: `Apps/PrinterUtilities/Home/`. Model: `Sources/PrinterUtilitiesModel/Home/`
(`HomeJobs.swift` maps jobs to commands, `HomeModel.swift` runs them). Tests:
`HomeTests`, `HomeCatalogTests` in `Tests/PrinterUtilitiesModelTests`.

## Printer family

Home sends G80 Utility's commands to a G80 and POS Printer Test's commands to any other
receipt printer. The family is chosen in this order:

1. The choice the user made for this printer, kept in the `HomePrinterFamilies` default,
   keyed by `usb:VID:PID:serial`, `tcp:host` or `serial:path`.
2. For USB, the existing tool suggestion (`ToolSuggestion.tool(for:)`).
3. Otherwise Home asks once: **Gainscha G80** or **Other receipt printer**. No card is shown
   until the user answers. The **Printer type** picker changes the choice later.

## Jobs and commands

Every control uses a command builder the tools already have. Nothing is new on the wire: each
model test compares Home's bytes with the existing builder's output.

| Job | Control | G80 (G80 Utility) | Rows | POS (POS Printer Test) | Rows |
| --- | --- | --- | --- | --- | --- |
| Network | Current IP | `Parameter.ip`, `.gateway` read | G039, G040 | Not readable | — |
| Network | Fixed address | `Parameters.write(.ip)`, `.write(.gateway)` | G067, G068 | `NetSettings.setAddressCommand` (IP, mask, gateway) | 131 |
| Network | DHCP on/off | Not offered | — | `POSCommand.dhcp(enabled:)` | 14, 15 |
| Network | Find printers | `AutoIP.search` | POS 140 | `AutoIP.search` | 140 |
| Printer (top of Home) | Check connection, network only | `LANTools.connectTest` (opens and closes TCP, writes nothing) | POS 8 | same | 8 |
| Beep | Beeper on/off | `DIP.packet`, bit 1; read `Parameter.dip`, `.bits` | G097, G103, G064, G065 | `POSCommand.buzzer` (POS-76 only) | 55 |
| Beep | Beep on cut | `CutBeep.packet`, keeps the count and duration read; read `Parameter.beep` | G076–G078, G066 | `POSCommand.cutWithBeep` | 65 |
| Characters | Chinese characters | `DIP.packet`, bit 3 | G099, G103 | Not offered | — |
| Characters | Character set | `Parameter.page.setting` (= `CodePage.setting`); read `Parameter.page` | G079, G048 | `POSCommand.setPrinterCodePage` | 56 |
| Characters | Print sample | `G80.transfer` of `Characters.txt` | G027 | `ContentBuffer.payload` + `PrintJobBuilder.job` of `Characters.txt` | 16 |
| Paper and cutting | Paper width | `Parameter.width.setting`; read `Parameter.width` | G090, G058 | `POSCommand.paperWidth(index:)` | 66 |
| Paper and cutting | Automatic cut | `DIP.packet`, bit 0 | G096, G103 | Not offered | — |
| Paper and cutting | Print density | `Parameter.density.setting`; read `Parameter.density` | G088, G056 | `POSCommand.density(level:)` | 68 |
| Test | Print test page | `PrinterTest.short.packet` | G129 | `POSCommand.selfTest` | 31 |
| Test | Cut paper | `Session.cuts("1")` | G132 | `POSCommand.cutPaper` | 27 |
| Test | Open drawer | `PrinterTest.drawer.packet` | G134 | `POSCommand.openCashDrawer` | 28 |

G-rows are in [g80-checklist.md](g80-checklist.md); numbered rows in
[postest-checklist.md](postest-checklist.md). A control a family has no command for is not
shown (`HomeControl.offered(for:model:)`).

Character sets, each present in both tools' code page lists:

| Set | Printer table | Sample encoding |
| --- | --- | --- |
| Spanish / Western Europe | 16 | Windows-1252 |
| Portuguese | 3 | CP860 |
| English (US) | 0 | CP437 |
| Central Europe | 18 | CP852 |
| Cyrillic | 17 | CP866 |

The sample is `Characters.txt` encoded for the chosen set. Characters the set cannot encode
print as `?`.

### Not offered

| Asked for | Why |
| --- | --- |
| DHCP on a G80 | The G80 spec leaves the DHCP mode values (Static, Mode 1/2/3) unverified. |
| Subnet mask on a G80 | G80 Utility has no mask command. |
| Beep on error | The alarm command takes a mode and timeouts, not on/off. |
| Chinese characters and automatic cut on other printers | POS Printer Test only writes these inside a whole DIP byte, with no read, so one switch cannot change without guessing the others. |
| Beeper on POS-58 and POS-80 | POS Printer Test's buzzer command is in its POS-76 group. |
| 58/80 mm on other printers | POS Printer Test's width command sets a print width (48–80 mm). Home lists those values. |

## Reads

Home sends nothing on launch, when it appears or when the printer changes. A G80 read sends
bytes (the communication probe and one request per field), so Home reads only when the user
clicks **Read settings**. POS Printer Test has no read commands.

**Read settings** uses `G80Command.readFields` with `HomeCommands.readAll` (IP, gateway, code
page, density, width, DIP mode, software DIP values, cut beeper). It runs as an operation and
leaves G80 Utility's Parameter Setting form untouched. The DIP controls need a read showing
software DIP mode and a known baud rate; with hardware DIP they show **DIP switches**.

## Writes

Each write is a `PrinterOperation` accepted by `PrinterDispatch.acceptSelected`:

- G80: `G80Command.labeled(packets, detail:)` run through `Model.outcome(of:)` on gate owner `.g80`.
- POS: `POSPayload` run through `POSAppModel.attempt(_:)` on gate owner `.pos`.

Settings confirm through `ConfirmedPrinterButton`; the question names the printer and the
exact value, taken from the bytes sent: an address in canonical form, and for beep on cut
the on/off, duration and count the packet carries. Test actions and the sample are one
click. An operation accepted for one printer is refused if the bar points at another by the
time it runs, and that check runs again before each packet: a G80 fixed address is two
setters, and if the printer changes after the first, Home says “1 of 2 steps sent” instead
of success.

**Find printers** sends from the interface chosen in POS Printer Test's Local IP, captured
at the click, and is refused if that interface is gone.

After a G80 setting, Home reads the field back and shows **Saved. The printer reports …**
or says what it still reports. A POS setting shows **Sent. This printer cannot report the
setting back.**

Changing the address of a printer reached over the network tells the user, before the
confirmation, where the printer will answer. After success the connection bar follows the new
address, and the family choice moves with it.
