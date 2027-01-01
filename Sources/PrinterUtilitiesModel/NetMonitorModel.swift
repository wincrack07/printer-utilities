import POSTestCore
import PrinterKit
import SwiftUI

/// Net Monitor (dialog 191): polls a printer's admin port 4000 and shows its ten lamps.
/// It lives in ``POSAppModel`` so closing the main window can stop it.
@MainActor public final class NetMonitorModel: ObservableObject {
    @Published public var leds = NetMonitor.allBlack
    @Published public var state: LocalizedStringKey = ""
    @Published public private(set) var running = false
    /// The host being polled while running.
    @Published public private(set) var host: String?
    /// The latest loop's task, kept until it has finished.
    private var task: Task<Void, Never>?
    /// The run whose task ``task`` is.
    private var taskRun = 0
    /// Tags each run; callbacks from an earlier run are ignored.
    private var generation = 0
    private let dispatch: PrinterDispatch

    init(dispatch: PrinterDispatch) {
        self.dispatch = dispatch
    }

    /// Start polling `host`. A loop still finishing after Stop is awaited first, so two
    /// loops never run at once.
    public func start(host: String, timeout: Int) {
        guard !running else {
            state = "Monitoring is already running"
            return
        }
        // A valid address, in its canonical form; never a host name.
        guard let host = IPv4Octets(host)?.description else {
            state = "Monitoring stopped"
            return
        }
        // The host and port are fixed now; every reconnect is checked by the dispatch.
        let operation: PrinterOperation
        do {
            operation = try dispatch.acceptExplicit(
                .netMonitor, owner: .pos, destination: .tcp(host: host, port: NetMonitor.port, connectTimeout: .seconds(timeout)),
                name: host, detail: nil)
        } catch {
            state = "Monitoring stopped"
            return
        }
        generation += 1
        let run = generation
        running = true
        self.host = host
        state = "Connecting…"
        let (factory, log, previous) = (dispatch.monitorFactory(operation), dispatch.log, task)
        taskRun = run
        task = Task { [weak self] in
            await previous?.value
            if !Task.isCancelled {
                // A refused poll (window closed, operation stale) ends the loop: nothing more is sent.
                await NetMonitor.run(host: host, connectTimeout: .seconds(timeout), factory: factory, log: log,
                                     ends: { $0 is OperationRefused }) { event in
                    await MainActor.run { self?.handle(event, run: run) }
                }
            }
            self?.ended(run: run)
        }
    }

    private func handle(_ event: NetMonitorEvent, run: Int) {
        guard run == generation else { return }
        switch event {
        case .leds(let leds): self.leds = leds
        case .connected: state = "Connected, monitoring"
        case .disconnected: state = "Not connected, retrying"
        case .stopped: break
        }
    }

    /// A loop's task returned. Only the current run may change what is shown.
    private func ended(run: Int) {
        if run == generation, running {
            running = false
            host = nil
            state = "Monitoring stopped"
        }
        if run == taskRun { task = nil }
    }

    /// Stop polling. The display shows stopped at once; the loop's own end is ignored.
    public func stop(reason: LocalizedStringKey? = nil) {
        task?.cancel()
        guard running else { return }
        generation += 1
        running = false
        host = nil
        state = reason ?? "Monitoring stopped"
        leds = NetMonitor.allBlack
    }

    /// Stop polling and wait until every loop started so far has closed its connection.
    public func stopAndWait() async {
        let last = task
        stop()
        await last?.value
        if task == last { task = nil }
    }
}
