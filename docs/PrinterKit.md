# PrinterKit

PrinterKit is a macOS 13+ Swift package. Import `Foundation` and `PrinterKit`
for the examples below. Import `SwiftUI` and `PrinterKitUI` for the shared
macOS views. The apps target macOS 14.

## Connection contract

Create one actor per connection. A private queue serializes operations,
including the complete write and read in `exchange`. Separate calls can have
another caller scheduled between them. Keep a firmware session under one
owner. Opening is idempotent. Close the link when the action or session ends.
The following helper is used throughout the examples.

```swift
import Foundation
import PrinterKit

func withPrinter<T>(_ printer: any PrinterTransport,
                    body: () async throws -> T) async throws -> T {
    try await printer.open()
    do {
        let value = try await body()
        await printer.close()
        return value
    } catch {
        await printer.close()
        throw error
    }
}
```

- `write(_:options:)` loops over partial transfers. `WriteOptions` defaults
  to a ten-second budget and one logical chunk. Its progress closure runs on
  the I/O queue. Hop to the main actor to update UI.
- `read(exactly:timeout:)` throws `TransportError.timeout` with the partial
  bytes and count. `read(upTo:timeout:)` waits for the first byte, then
  collects until the limit or a quiet interval of 50 ms. Pass
  `interByteGap:` to change that interval. Empty data means no reply.
- `exchange(_:responseLength:timeout:)` discards pending input for a nonzero
  response length, then writes and reads under one deadline. Use plain
  `write` for settings that return no ACK. A successful write only confirms
  host-side acceptance. Never automatically replay a timed-out command.
- Cancel the calling task to stop a transfer. Blocking waits normally check
  cancellation at least every 250 ms. Queued calls wait for the preceding
  operation to finish. OS device acquisition and driver shutdown can take
  longer. Close follows pending operations. If an async write has uncertain
  completion, the affected connection is discarded.
- `TransportError.localizedDescription` follows the system language. Its
  `failureReason` carries technical details. Attach a main-actor `TrafficLog`
  with `await printer.setTrafficLog(log)`. Entries contain timestamps, direction
  and bytes. They can include passwords and other sensitive data. Use
  `clear()` after such operations and review `exportText()` before sharing.

## Transport examples

These are callable functions. Only run them on an explicitly selected
printer, after confirming any side effects. The mock is safe offline.

### Mock

```swift
func mockStatus() async throws -> Data {
    let link = MockTransport(replies: [Data([0x12])], maxWrite: 2, maxRead: 1)
    return try await withPrinter(link) {
        try await link.exchange(ESCPOS.realTimeStatus(.printer),
                                responseLength: 1, timeout: .seconds(1))
    }
}
```

Each logical write releases one scripted reply. `await link.writes` contains
the actual accepted fragments. Use `enqueueInput` for unsolicited input.

### Serial

```swift
func serialStatus(_ port: SerialDevice) async throws -> Data {
    let config = SerialConfiguration(baud: 115200, flow: .rtsCTS, dtr: true)
    let link = SerialTransport(path: port.path, configuration: config)
    return try await withPrinter(link) {
        try await link.exchange(Data([0x1f, 0x1b, 0x10, 4, 0]),
                                responseLength: 9, timeout: .milliseconds(500))
    }
}
```

Populate the picker with `try await SerialTransport.discover()`. Some serial
services belong to unrelated equipment. Avoid automatic opens. Supported
settings include 5–8 data bits, none/even/odd parity, one or two stop bits,
RTS/CTS, DTR/DSR, XON/XOFF and combined RTS/CTS with XON/XOFF. Darwin
termios cannot represent every Windows combo entry, including four data
bits, arbitrary mark/space parity or an independent 1.5-stop-bit option.
Nonstandard speeds use IOSSIOSPEED and depend on the adapter. Use
`setLines(dtr:rts:)` for manual lines and `flush(input:output:)` to discard
queued bytes. Opening flushes both directions.

Closing drains first, so a write followed by `close()` does not lose its
tail: closing a nonblocking terminal would otherwise discard queued output.
`tcdrain` has no timeout and blocks while CTS holds output back, so a helper
thread drains, restores the original terminal settings and closes the
descriptor. `close()` waits up to the drain limit: by default 2 s plus the
time 16 KiB takes at the configured baud, at most 30 s (only the
pseudo-terminal initializer used by tests can change it). After the limit
the stalled output is discarded with `tcflush`, which releases the helper,
and `close()` returns about a second later at most. The descriptor is never
closed under a blocked call.

### USB printer class

```swift
func usbStatus(_ device: USBPrinter) async throws -> Data {
    let link = USBPrinterTransport(locationID: device.locationID,
                                   interfaceNumber: device.interfaceNumber)
    return try await withPrinter(link) {
        try await link.exchange(ESCPOS.realTimeStatus(.paper),
                                responseLength: 1, timeout: .seconds(1))
    }
}
```

Use `try await USBPrinterTransport.discover()` for a snapshot or
`for await printers in USBPrinterTransport.devices()` for the initial list
and IOKit hot-plug updates. The default initializer selects the first
openable printer interface. A location ID identifies a physical port, so a
replacement device in the same port may have a different serial number.
`USBPrinterTransport(printer:)` also pins the attach: the device's `sessionID`
and the interface's I/O Registry entry ID (`registryEntryID`), which lives for
one attach and identifies it when the device reports no session ID. If another
device was attached on that port since discovery, opening fails with
`deviceNotFound`. A printer with neither ID is never opened this way, because
another device on its port could not be told apart (`USBPrinterTransport.Match`).

Only plain printer interfaces are listed and opened: class 7, subclass 1,
protocol 2 (bidirectional) or protocol 1 (unidirectional). IPP over USB
(protocol 4), IEEE 1284.4 (protocol 3), vendor protocols and other subclasses
are excluded, because they are not raw ESC/POS pipes. Discovery reads the
class, subclass and protocol of the interface the registry publishes (its
current alternate setting) and reports it as `USBPrinter.framing`. Opening
parses the whole configuration descriptor with `USBInterfaceSelection`, a pure
function tested over synthetic descriptors: it prefers a bidirectional
alternate setting with bulk OUT and IN, falls back to a unidirectional one,
selects that alternate setting before creating pipes and uses its endpoints.
An interface whose published alternate setting is IPP over USB is not listed
even if another alternate setting is a printer.

Each `USBPrinter` carries the vendor and product IDs, the product,
manufacturer and serial strings and, when the registry reports it, the
device's USB `sessionID`, which grows with each attach. Discovery only reads
the registry; it never opens an interface. `USBPrinter(vendorID:productID:…)`
builds a value for tests.

IOUSBHost first requests normal interface access. If CUPS or another driver
owns the interface, a busy/exclusive error becomes `TransportError.deviceBusy`.
Its `recoverySuggestion` names the remedy (remove the printer from System
Settings › Printers & Scanners or let its jobs finish) and `userMessage`
joins description and remedy for a status line.
Allow pending print jobs to finish or use the queue for printing. An explicit
`requestExclusive: true` retries a busy open with `deviceSeize`, asking the
owner to release the interface. The library never force-captures a USB device,
resets the bus or unloads drivers. On a unidirectional interface writes work
and every read throws `TransportError.writeOnly`, whose message says the
printer is write-only on USB. None of this has been verified on hardware:
no printer, composite device or IPP-over-USB device was attached.

### HID bootloader

```swift
func readOption(_ descriptor: HIDPrinter) async throws -> Data {
    let filter = HIDMatch(locationID: descriptor.locationID)
    let hid = HIDTransport(match: filter, reportID: 1, reportSize: descriptor.outputSize)
    return try await withPrinter(hid) {
        try await hid.discardInput()
        try await hid.setOutputReport(Data([1]), id: 1, size: descriptor.outputSize,
                                      timeout: .seconds(1))
        try await Task.sleep(for: .seconds(2))
        return try await hid.getInputReport(id: 1, size: descriptor.inputSize,
                                            timeout: .seconds(3))
    }
}
```

`await HIDTransport.discover()` defaults to VID 28E9 and PID 028B.
`HIDMatch` also accepts usage page, usage and location. Confirm the descriptor,
including its input ID, before using the example. A numbered report's size
includes its ID. Pass payload bytes only. `HIDTransport.report(_:id:size:)`
adds the ID once, zero-fills and rejects oversized payloads. ID zero leaves
the prefix out. Input arrives by interrupt callback and is returned without
the ID. Explicit report calls log the wire bytes. Stream calls use payloads.

`getInputReport(id:size:timeout:)` waits for the next report with that ID.
`getNextInputReport(size:timeout:)` takes the next queued report whatever its
ID, as bootloader hosts that ignore the ID do, and returns it without its
leading ID byte (unnumbered reports have none). `size` is an upper bound for
the whole report including the ID; a larger report throws
`invalidParameter`. With nothing queued before `timeout` it throws
`TransportError.timeout` with no data. Reports that arrived before the call,
including stale ones, are returned first, so call `discardInput()` before the
request whose reply you want. The G80 updater reads every bootloader reply
this way.

The G80 data phase needs at least 64 output bytes for ID 1, opcode 3 and
62 data bytes. The app must implement firmware validation, erase, chunk
construction, ACK checks and finalization from the G80 specification.
The library never flashes firmware automatically. A driver may finish a
submitted output after a task times out. Do not retry blindly.

### TCP and LAN

```swift
func tcpStatus(host: String) async throws -> Data {
    let link = TCPTransport(host: host, port: 9100, connectTimeout: .seconds(2))
    return try await withPrinter(link) {
        try await link.exchange(ESCPOS.realTimeStatus(.printer),
                                responseLength: 1, timeout: .seconds(1))
    }
}

func findPrinters(on interface: IPv4Interface) async throws -> [UDPBroadcast.Reply] {
    let replies = try await UDPBroadcast.send(Data("XP0001FIND".utf8),
        to: "255.255.255.255", port: 9000, interface: interface,
        localPort: 9000, window: .seconds(2))
    return replies.filter { $0.data.count == 34 &&
        String(decoding: $0.data.prefix(11), as: UTF8.self).uppercased() == "XP0001FOUND" }
}
```

Use `try IPv4Interface.local()` for address, mask and directed broadcast.
The UDP helper also accepts unicast targets. The app should deduplicate
discovery replies by MAC. POS NetMonitor uses a separate TCP connection to
port 4000. `try await TCPTransport.testConnection(host: host)` connects and
closes without sending data. `try await ICMPPing.ping("127.0.0.1")` returns
a round-trip duration over an unprivileged datagram socket. UDP and ping
require numeric IPv4. TCP accepts hostnames. Local network privacy settings,
firewalls and printer support can affect results.

### CUPS

```swift
func driverTest(queue: String, rawJob: Data?) async throws -> String {
    if let bytes = rawJob {
        return try await SpoolerPrinting.raw(bytes, queue: queue)
    }
    return try await SpoolerPrinting.text("Driver test\n", queue: queue)
}
```

Use `try await SpoolerPrinting.queues()` to list configured destinations.
The return value from submission is lp's receipt. Raw support and text
filtering depend on the queue. CUPS cannot provide a bidirectional status
stream. Cancelling a task does not recall an accepted print job.

## Building jobs

```swift
func makeReceipt(_ logo: MonoBitmap) throws -> Data {
    var job = ESCPOS.initialize + ESCPOS.align(.center)
    job += try ESCPOS.raster(logo)
    job += try PrinterTextEncoding.cp437.encode("Café\n", lineEnding: .crlf,
                                                 unmappable: .fail)
    job += try ESCPOS.qrCode(Data("example".utf8), moduleSize: 4)
    job += ESCPOS.feed(lines: 2) + ESCPOS.cut(.partial, feed: 0)
    return job
}

func copies(_ link: any PrinterTransport, job: Data) async throws {
    let options = WriteOptions(chunkSize: 4096, interChunkDelay: .milliseconds(10),
                               timeout: .seconds(15))
    try await link.sendRepeatedly(count: 2, interval: .milliseconds(500),
                                  options: options) { _ in job }
}
```

- `sendRepeatedly` supplies a one-based copy number. Omit count to continue
  until cancellation. The next interval begins after the previous write.
- `HexCodec.parse` accepts whitespace, common separators and single nibbles.
  `.strictG80` removes only ASCII spaces and requires complete hexadecimal
  byte pairs. Use `HexCodec.format(data, separator: "")` for contiguous hex.
- `TextEncoding` aliases `PrinterTextEncoding`. Use `windowsCodePage(_:)` or
  `common`. CP936 is GBK, 54936 is GB18030 and 20936 is GB2312. A Windows
  code page number differs from the device-specific `ESCPOS.codePage`
  index. Choose the matching printer table. Unmappable policies are
  `.fail`, `.replace(byte)`, `.question` and `.skip`.
- `MonoBitmap.load(contentsOf:maxWidth:conversion:threshold:)` uses ImageIO.
  For G80, use unscaled `.average`, `.iterativeG80` and
  `ESCPOS.defineNV(images, alignment: .bottom)`. Validate G80's 640 × 2304
  device limits in the app. POS uses `.posPrinterTest` with the default
  threshold and top alignment. `.floydSteinberg(128)` is optional.
- `ESCPOS` also builds ESC * bands, GS v 0, FS q/p, keyed graphics, drawer
  pulses, barcodes with HRI, QR and PDF417. Graphics use the standard k+11
  store length. POS's legacy k+9 length, vendor QR dialect, wrappers, extra
  terminators, storage limits and actual symbol capacity belong in the app.
  `QRCodeImage.make` generates a local bitmap with configurable ECC, scale
  and quiet zone. NV definitions can overwrite existing logos.
- `IniFile` preserves comments, unknown keys and order. Use
  `ini["QR", "Scale"] = "4"` and `try ini.write(to: url, encoding: .gbk)`.
  The default write encoding is UTF-8. Specify the intended ANSI encoding
  for legacy files. Output normalizes mixed line endings to one separator.

## UI and validation

`PrinterShell` combines `ConnectionBar` and `HexConsole`. Share one
`PrinterConnection` per window. When another model owns discovery, as
Printer Utilities' `USBAutoDetect` does, feed its snapshots with
`setPrinters(_:)` and list serial ports with `refreshSerialPorts()`; neither
opens a device. `USBPrinterPicker`, `SerialDevicePicker`,
`TrafficLogView`, `IPv4Field` and `ConfirmedPrinterButton` can also be used
independently. Both products carry English and Spanish catalogs.

`PrinterConnection.state` is idle, opening, connected or closing.
`disconnect()` is idempotent and also cancels an open in flight: a transport
whose open returns afterwards is closed and never becomes `transport`.
Set `authorize` to refuse opens and writes unless the caller holds what it
needs (Printer Utilities requires the console's gate lease) and `resolveUSB`
to let another model resolve the USB choice. Opening a transport and writing
to it are `package`: outside the package, the connection is opened by
`ConnectionBar` or by the app's own dispatch, and written by `HexConsole`.
`ConfirmedPrinterButton` and `HexConsole` take a `prepare` closure that
builds an immutable `PrinterConfirmable` operation when the alert opens (its
question, detail and destination are shown) and a `perform` closure that
receives exactly that operation.

Run `make test` for offline packet, image, encoding, discovery and loopback
tests. Run `make apps` for signed local bundles. Hardware transfers, hot-plug
with a real printer, driver contention, line levels, nonstandard baud rates,
printer output, persistent writes, firmware and real CUPS submissions have
not been verified. Never use an unrelated serial or HID device for testing.
