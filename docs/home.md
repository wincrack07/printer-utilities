# Home

Home is the first screen. It shows the selected printer and one card per job. G80 Utility
and POS Printer Test are unchanged and sit under **Advanced** in the sidebar.

![Home](screenshots/app/en/home.png)

Views: `Apps/PrinterUtilities/Home/`. Model: `Sources/PrinterUtilitiesModel/Home/`
(`HomeJobs.swift` maps jobs to commands, `HomeModel.swift` runs them). Tests:
`HomeTests`, `HomeSafetyTests`, `HomeCatalogTests` in `Tests/PrinterUtilitiesModelTests`.

## Printer family

Home sends G80 Utility's commands to a G80 and POS Printer Test's commands to any other
receipt printer. The family is chosen in this order:

1. The choice the user made for this printer, kept in the `HomePrinterFamilies` default,
   keyed by `usb:VID:PID:serial`, `usb:VID:PID:location`, `tcp:host` or `serial:path`.
2. For USB, the existing tool suggestion (`ToolSuggestion.tool(for:)`).
3. Otherwise Home asks: **Gainscha G80** or **Other receipt printer**. No card is shown
   until the user answers. The **Printer type** picker changes the choice later.

A USB serial number tells printers apart, so its choice always applies. A network address,
a serial port and a USB printer without a serial number can belong to another printer
later: a DHCP address is reused, another printer goes on the same cable or USB port. For
those the remembered choice applies only while it is settled:

- the printer the app was launched with (the address, port or first USB attach in
  Printer.ini);
- a printer the user chose a family for in this run (for USB without a serial number, that
  one attach: plugged in again, it is asked again);
- the address a printer was followed to after **Set** (see below).

Changing the printer IP or the serial port forgets what was settled for the old one. An
unsettled identity with a remembered choice asks again; with none, USB uses the suggestion.

## Jobs and commands

Every control uses a command builder the tools already have. Nothing is new on the wire: each
model test compares Home's bytes with the existing builder's output.

| Job | Control | G80 (G80 Utility) | Rows | POS (POS Printer Test) | Rows |
| --- | --- | --- | --- | --- | --- |
| Network | Current address | `Parameter.ip`, `.gateway` read | G039, G040 | Not readable | — |
| Network | New IP address, Gateway, **Change address** | `Parameters.write(.ip)`, `.write(.gateway)` | G067, G068 | `NetSettings.setAddressCommand` (IP, mask, gateway) | 131 |
| Network | DHCP on/off | Not offered | — | `POSCommand.dhcp(enabled:)` | 14, 15 |
| Network | Find printers | `AutoIP.search` | POS 140 | `AutoIP.search` | 140 |
| Printer (top of Home) | Check connection, network only | `LANTools.connectTest` (opens and closes TCP, writes nothing) | POS 8 | same | 8 |
| Beep | On cut | `CutBeep.packet`, keeps the count and duration read; read `Parameter.beep` | G076–G078, G066 | `POSCommand.cutWithBeep` | 65 |
| Beep | Beeper on/off | `DIP.packet`, bit 1; read `Parameter.dip`, `.bits` | G097, G103, G064, G065 | `POSCommand.buzzer` (POS-76 only) | 55 |
| Characters | Chinese characters | `DIP.packet`, bit 3 | G099, G103 | Not offered | — |
| Characters | Character set | `Parameter.page.setting` (= `CodePage.setting`); read `Parameter.page` | G079, G048 | `POSCommand.setPrinterCodePage` | 56 |
| Characters | Print characters | `G80.transfer` of `Characters.txt` | G027 | `ContentBuffer.payload` + `PrintJobBuilder.job` of `Characters.txt` | 16 |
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

What the user typed or chose on the cards is kept in `HomeModel.form` for one printer and
family, and starts over when either changes. A choice gives way when a new read changes the
value it was made against.

What a row shows:

- A G80 setting not read yet is dimmed and shows no value (no segment selected, “—” in a
  menu) until **Read settings**, which stays the prominent button until then. Afterwards
  the value read is selected.
- A POS setting cannot be read: its row starts with nothing selected and, after a
  successful **Set**, shows the value sent (`HomeForm.sent`) until the form starts over.
- **Set** appears only while the row holds a choice that differs from that value
  (`HomeModel.pending`). The address's button, **Change address**, is always shown and
  is enabled once the new address (and mask, for POS) and gateway are valid and differ from
  the ones read.
- **Beep** lists **On cut** (the cut beep) before **Beeper** (the buzzer switch). The specs
  do not say when the buzzer sounds, so its row is not named after an occasion. The
  confirmation calls the cut beep **Beep on cut**.
- Print density shows the level numbers only: neither spec says which end prints darker
  ([first-hardware-test.md](first-hardware-test.md) leaves it to the hardware test).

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

### Values written whole

Two G80 controls write a packet that also carries values Home did not change:

| Group | Controls | The packet also carries |
|---|---|---|
| Software DIP (`DIP.packet`) | Beeper, Chinese characters, Automatic cut | the baud and the other five switches |
| Cut beep (`CutBeep.packet`) | On cut | the duration and the count |

Those values come from the last read, so:

- `PrinterDispatch` counts, per group, every admitted write that may have changed it
  (`changeCount`). Reads, cuts, tests, counters, logos and packets for another known setting
  count for none; exactly one whole DIP packet counts for the DIP, exactly one whole cut beep
  packet for the cut beep; anything longer or concatenated (an editor transfer holding a cut
  beep and a DIP packet, say) counts for both, like bytes the app cannot classify; bytes
  the app cannot classify (POS sends, the console, firmware, Factory Default, other bytes) count
  for both. A write to any printer counts, because the app cannot tell whether a network
  address and a USB attach are the same printer.
- Each reading records the counts taken just before it ran. A control refuses to build its
  packet when its group changed since, with **Settings may have changed since the last
  read. Read again.** The operation carries the count it was built from, and `admit` refuses
  it with the same message if another write lands while the confirmation is open.
- The confirmation lists everything the packet carries, the change marked with “→”: for the
  DIP the baud and all six switches, for the cut beep on/off, duration and count.

The other controls write one value each and need no read.

**Find printers** sends from the interface chosen in POS Printer Test's Local IP, captured
at the click, and is refused if that interface is gone.

After a G80 setting, Home reads the field back and shows **Saved. The printer reports …**
or says what it still reports. A POS setting shows **Sent. This printer cannot report the
setting back.** A setting's result shows under its own row (`HomeModel.messageSources`);
a test action's under its card. A success leaves after a few seconds, a failure when the
next action replaces it.

Changing the address of a printer reached over the network tells the user, before the
confirmation, where the printer will answer. Once the bytes are sent, Home checks before the
connection bar follows:

- G80: reads the IP at the new address (`G80Command.verifyAddress`, port 9100), up to three
  times a second apart; the printer must report that address.
- POS: opens and closes a connection at the new address (`connectTest`), writing nothing.

If the check fails, the bar stays on the old address and the card says so. If it passes, the
bar follows and the family choice moves with it, settled. If another family is remembered
for the new address, that choice is kept and Home asks.

Before the bar or the remembered family changes, Home checks again that the window session
and the bar's printer are still the ones the change was accepted for. If the user chose
another printer meanwhile (the POS check does not hold the bar), nothing else changes and
the card says **Sent. The printer selection changed meanwhile: nothing else was changed.**

The G80 check writes to the new address: the probe `1F 1B 10 04 00`, then the IP read
`1F 1B 1F 53 5A 4A 42 5A 46 30 10 01`, once per attempt, up to three times. The check
confirms that a printer answers at the new address with that address; it cannot tell
whether that is the same printer or a second device that took the same IP between the two
connections.
