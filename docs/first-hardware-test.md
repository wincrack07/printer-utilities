# First test on real printers

Until now the app has been tested with fakes, not printers. This is the order to try it on
hardware, from safest to riskiest. Finish each step before the next one, and stop at the
first surprise: copy the hex console's rows and
[open an issue](https://github.com/wincrack07/printer-utilities/issues).

Keep a text file open and write down, at every step, what the list says plus the commit you
built, your Mac and macOS version, and the time.

## 1. Nothing attached

Unplug every printer and open the app. Leave it on Home for a minute, then open G80 Utility,
POS Printer Test, the hex console, Advanced and Net Monitor without clicking anything that
sends. Close the window and open it again from the Dock, twice.

Expect: the console stays empty; nothing is listed in the bar.

Write down: anything that appears in the console or the status line.

## 2. One USB printer, discovery only

Plug in one printer. Do not click anything yet.

Expect: it appears in the bar and is selected; the console stays empty.

Write down: the name, manufacturer and serial number the bar shows; the tool the app
suggests; the USB vendor and product IDs (System Information › USB). Unplug it, wait, plug it
back in, and write down whether it is selected again.

## 3. Read-only commands on a G80

Print the printer's own self-test page (usually: hold FEED while switching it on). Then, in
G80 Utility, read the settings, the counters and the status. Nothing here changes the
printer.

Expect: the values read match the self-test page.

Write down: each value from the page next to the value read, and any field that differs or
stays empty.

## 4. One short line of text

In POS Printer Test's content area, set exactly this: content tab 1, **HEX** off, **Rep** 1,
**No.** off, **Timestamp** off. Type `TEST`, press Return so the text ends with a new line,
and click **Print**. Then connect the hex console and send `54 45 53 54 0A` (“TEST” and a
line feed).

Expect: each prints one line. The console shows `54 45 53 54 0D 0A` for Print (the text
area ends lines with CR LF) and `54 45 53 54 0A` for the console.

Write down: whether each printed once and only once. Then wait 10 seconds without doing
anything (the app closes an idle USB port after 5 seconds) and write down whether the
printer reacts. Switch to the other tool and back and confirm nothing prints.

## 5. Stopping things

- In G80 Utility, start the status monitor, then stop it. Start a timed send with a short
  text, let it print twice, then stop it.
- Connect the hex console, send one line, disconnect.
- With the monitor running, unplug the printer, then plug it back in.
- With the monitor running, close the window; open it again.

Expect: after each stop, unplug or close, nothing more prints and the console shows no new
writes. The status line says how many timed sends completed.

Write down: anything printed or logged after a stop.

Then plug in a second printer. Select the first one and read its settings again.

Expect: the values are the first printer's, not the second's.

Write down: which printer the bar selects when the second one arrives.

Unplug the second printer. Before anything else, check that the bar names the printer you
mean (its serial number, or its USB location when it has none) and select it again if not.

## 6. Network and serial

Use an isolated network (a switch or router with only the Mac and the printer) and settings
you do not mind losing. Connect over the network, then over serial if the printer has a
port, and repeat steps 3 and 4 on each. Try Ping, the connection test and Auto Set IP's
Search; Search does not change anything.

Expect: the same results as over USB.

Write down: the printer's address, mask and gateway before you start, and any step that
behaves differently from USB.

Serial speeds start at 1200 baud. Below 9600 everything takes longer: at 1200 baud a
full-size G80 logo (640 × 2304) takes about 26 minutes, and the app refuses a G80 write that
could not finish in 30 minutes at the port's speed (“Too large to send in one transfer”). Use
9600 baud or faster for logos.

## 7. One stored setting you can undo

Use print density. In G80 Utility's Parameter Setting, read it and write down its value.
Change it with the **Set** button on the density row only, read it back, set it back to
the value you wrote down, and read it again. Do not use **Write selected** for this: it
writes every checked field, can generate a new MAC address and writes the software DIP
switches with the baud, so it is not a first test. On a POS printer, use Home's **Set**
on Print density; it cannot be read back, so check the next print instead.

Expect: each read shows the value you set.

Write down: the three values read.

Then, one at a time: cut the paper; open the cash drawer. Write down the result of each.

Logos come last, and only if the logos stored in the printer are expendable or you have
them saved elsewhere: downloading replaces every stored logo. Connect the printer through one
interface only (unplug the network cable while you test over USB, and the other way round)
and stop the status monitor, timed send, AutoSend and Net Monitor first. Download one logo,
print it, erase it, and write down each result. Do not switch the printer off or close the
app while a logo is being sent.

If a logo transfer is cut anyway (cable pulled, printer switched off), switch the printer off
and on before anything else, whatever the bar shows. The app says how many bytes arrived, or
that it cannot tell, and the bar shows **Switch** *printer* **off and on** with **Restarted**
(several printers fold into one list, each with its own **Restarted**). Until you click
**Restarted**, the app sends nothing to any printer, from any tool, and the monitors stop: it
cannot tell whether a USB printer and a network address are the same machine. This holds
after quitting and opening the app again. Click **Restarted** only after the power cycle,
then start again whatever was queued or repeating (AutoSend, a timed send, the monitor):
none of it resumes by itself. Write down whether the printer printed garbage or kept a
broken logo before the restart.

## 8. Settings that can cut you off

Before this step, have all of these ready:

- The button reset procedure for your exact model, from its manual or vendor. G80
  Utility's **Factory default** does not restore factory values: it clears the counters,
  writes the settings currently in the form and prints the long self-test
  ([SPEC.md](specs/g80/SPEC.md#maintenance-and-factory), line 253).
- Written down from a read or the self-test page: DHCP on or off, MAC address, USB mode,
  baud rate and the DIP switch state (software or hardware, and each switch).
- A second way to reach the printer that you have already tried (USB and network, or
  serial).
- An unused IP address on the isolated network, reserved for the printer.

Change the IP address, the USB mode or the baud rate one at a time. Write down the old value
first, and how you will restore it. After a new address, Home follows it only once the
printer answers there; if it says it is still using the old one, switch the printer off and
on and use Find.

On a G80, that check writes to the new address: the probe `1F 1B 10 04 00` and the IP read
`1F 1B 1F 53 5A 4A 42 5A 46 30 10 01`, up to three times, a second apart. Expect them in a
capture. The check cannot tell the printer apart from a second device that took the same IP
between the two connections, so keep the new address unused on the test network.

Do not test Wi-Fi credentials in the first session.

Firmware: only on a spare printer, with firmware you have verified for that exact model and
a power supply that will not be unplugged. Before flashing anything, put the printer in
bootloader mode, open G80 Utility's Firmware tab and write down the device it shows, with
the vendor and product IDs from System Information › USB, without opening a file or
flashing. If it is not what you expect, stop there.

## What only a real printer can answer

The fakes cannot tell us these. Please report each one you can observe, with the model and
firmware version:

- Whether the G80's probe replies and read replies match what the parsers expect, and every
  field reads back without “Some values were not understood”.
- Whether the density levels map to what prints, and whether each software DIP switch acts
  as labelled (the polarity of Cutter, Beeper and Prohibit Chinese).
- If a logo definition is interrupted (unplugged mid-transfer), whether the printer
  recovers by itself or needs switching off and on.
- Whether a POS printer keeps a multi-image logo definition sent over separate TCP
  connections.
- Whether a G80 answers at a new IP address immediately, or only after a restart.
- Whether the USB port behaves after the app closes it when idle, whether serial flow
  control works, and the results of the cutter, drawer and, on a spare printer only,
  bootloader recovery.
