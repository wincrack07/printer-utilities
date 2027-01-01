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

Type one short line of text in POS Printer Test and send it.

Expect: one line prints; the console shows the bytes sent.

Write down: whether it printed once and only once. Then wait 10 seconds without doing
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

## 6. Network and serial

Use an isolated network (a switch or router with only the Mac and the printer) and settings
you do not mind losing. Connect over the network, then over serial if the printer has a
port, and repeat steps 3 and 4 on each. Try Ping, the connection test and Auto Set IP's
Search; Search does not change anything.

Expect: the same results as over USB.

Write down: the printer's address, mask and gateway before you start, and any step that
behaves differently from USB.

## 7. One stored setting you can undo

Pick one setting you can set back, such as print density. Read it and write down its value.
Change it, read it back, set it back to the value you wrote down, and read it again.

Expect: each read shows the value you set.

Write down: the three values read.

Then, one at a time: download a logo and print it, erase it; cut the paper; open the cash
drawer. Write down the result of each.

## 8. Settings that can cut you off

Change the IP address, the USB mode or the baud rate only if you know how to get back: the
printer's reset procedure, a second connection that still works, or the manual. Write down
the old value first, and how you will restore it.

Firmware: only on a spare printer, with firmware you have verified for that exact model and
a power supply that will not be unplugged. Before flashing anything, put the printer in
bootloader mode, open G80 Utility's Firmware tab and write down the device it shows, with
the vendor and product IDs from System Information › USB, without opening a file or
flashing. If it is not what you expect, stop there.
