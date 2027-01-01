import Foundation

/// CUPS jobs submitted to the local scheduler with the system lp utilities.
public enum SpoolerPrinting {
    /// Installed CUPS destination names, including disabled destinations.
    public static func queues() async throws -> [String] {
        try await ChannelRunner(label: "PrinterKit.Queues").runDetached { flag in
            let output = try run("/usr/bin/lpstat", ["-p"], flag)
            return output.split(separator: "\n").compactMap { line in
                let words = line.split(separator: " ")
                return words.count > 1 && words[0] == "printer" ? String(words[1]) : nil
            }
        }
    }

    /// Submit unfiltered bytes. Returns lp's job receipt. The queue must support raw jobs.
    @discardableResult public static func raw(_ data: Data, queue: String, title: String = "ESC/POS") async throws -> String {
        try await submit(data, to: queue, title: title, raw: true)
    }

    /// Submit UTF-8 text through CUPS text filters. Returns lp's job receipt.
    @discardableResult public static func text(_ string: String, queue: String, title: String = "Text") async throws -> String {
        try await submit(Data(string.utf8), to: queue, title: title, raw: false)
    }

    private static func submit(_ data: Data, to queue: String, title: String, raw: Bool) async throws -> String {
        guard !queue.isEmpty, !queue.hasPrefix("-"), !data.isEmpty, !queue.utf8.contains(0), !title.utf8.contains(0)
        else { throw TransportError.invalidParameter("CUPS") }
        return try await ChannelRunner(label: "PrinterKit.CUPS").runDetached { flag in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
            else { throw TransportError.posix("CUPS") }
            defer { try? FileManager.default.removeItem(at: file) }
            try flag.check()
            return try run("/usr/bin/lp", ["-d", queue, "-t", title, "-o", raw ? "raw" : "document-format=text/plain", file.path], flag)
        }
    }

    private static func run(_ path: String, _ args: [String], _ flag: CancellationFlag) throws -> String {
        try flag.check()
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C", "LANG": "C"]) { _, new in new }
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch { throw TransportError.openFailed(error.localizedDescription) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let response = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "/usr/bin/lpstat" && response.localizedCaseInsensitiveContains("no destinations") { return "" }
        guard process.terminationStatus == 0 else {
            throw TransportError.ioError(code: process.terminationStatus, message: response)
        }
        return response
    }
}
