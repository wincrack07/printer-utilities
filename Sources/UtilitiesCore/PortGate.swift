import Foundation

/// Who is using the printer connection.
public enum GateOwner: String, Sendable, CaseIterable {
    /// The G80 Utility tool.
    case g80
    /// The POS Printer Test tool.
    case pos
    /// The shared hex console while it holds a connection open.
    case console
}

/// A named piece of work holding the gate. The name is already localized by the caller.
public struct GateActivity: Equatable, Sendable {
    /// Tool or console that started the work.
    public let owner: GateOwner
    /// Label for status messages, such as "Status monitor".
    public let name: String

    /// Describe a piece of work for status messages.
    public init(_ owner: GateOwner, _ name: String) {
        self.owner = owner
        self.name = name
    }
}

/// Thrown when another owner holds a long operation. Nothing was sent.
public struct GateBusyError: Error, Equatable, Sendable {
    /// The long operation that refused the request.
    public let holder: GateActivity
}

/// A long operation's claim on the gate. Pass it back to ``PortGate/end(_:)``.
public struct GateLease: Hashable, Sendable {
    fileprivate let id: UInt64
}

/// The single gate every write to the selected printer goes through.
///
/// Rules, in order:
/// 1. A long operation (timer, AutoSend, firmware flash, connected hex console) holds a
///    lease. While one owner holds a lease, requests from every other owner are refused
///    at once with ``GateBusyError``. The owner's own requests still run.
/// 2. Short operations (one action or one queued send) of one owner may overlap; each
///    tool serializes its own work. A short operation of another owner waits, first come
///    first served, until the running ones finish.
/// 3. The port belongs to whoever used it last. Before another owner's work starts,
///    the previous owner's release handler runs (POS closes its idle-held port), so the
///    two tools never hold the same device open at once.
///
/// Switching tools does nothing here: ports are released only when the other owner
/// actually needs them, or by the owner's own rule (POS idle close, G80 close after
/// each action).
@MainActor
public final class PortGate: ObservableObject {
    private struct Waiter {
        let owner: GateOwner
        let id: UInt64
        let continuation: CheckedContinuation<Void, Error>
    }

    /// Long operations in progress. All belong to one owner.
    @Published public private(set) var leases: [GateLease: GateActivity] = [:]
    /// Short operations running, per owner. At most one owner is nonzero.
    @Published public private(set) var running: [GateOwner: Int] = [:]
    /// Requests waiting for another owner's short operations.
    @Published public private(set) var waiting = 0
    /// Owner whose work ran last; its release handler runs before another owner starts.
    public private(set) var lastOwner: GateOwner?
    /// True while the window that owns the gate closes: every request is refused.
    @Published public private(set) var closed = false

    private var waiters: [Waiter] = []
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    private var releasers: [GateOwner: @MainActor () async -> Void] = [:]
    private var nextID: UInt64 = 0

    /// An idle gate.
    public init() {}

    /// The long operation shown in status lines, if any.
    public var longActivity: GateActivity? { leases.values.sorted { $0.name < $1.name }.first }

    /// True while anything holds or waits for the gate.
    public var isBusy: Bool { !leases.isEmpty || running.values.contains { $0 > 0 } || waiting > 0 }

    /// Whether `owner` would be refused right now.
    public func refusal(for owner: GateOwner) -> GateActivity? {
        leases.values.first { $0.owner != owner }
    }

    /// The other owner whose running or queued short work `owner` would wait for, if any.
    public func waitingFor(_ owner: GateOwner) -> GateOwner? {
        if let other = running.first(where: { $0.key != owner && $0.value > 0 })?.key { return other }
        return waiters.first { $0.owner != owner }?.owner
    }

    /// Code that closes whatever the owner keeps open between operations.
    public func setReleaser(_ owner: GateOwner, _ release: @escaping @MainActor () async -> Void) {
        releasers[owner] = release
    }

    private func others(running owner: GateOwner) -> Bool {
        running.contains { $0.key != owner && $0.value > 0 }
    }

    private func admissible(_ owner: GateOwner, behind index: Int) -> Bool {
        !others(running: owner) && !waiters.prefix(index).contains { $0.owner != owner }
    }

    /// Wait for admission, then run the previous owner's release handler. On return the
    /// owner's running count includes this request. A task cancelled while it waits leaves
    /// the queue at once; one cancelled after admission gives its turn back. Either way it
    /// throws `CancellationError` and nothing runs.
    private func admit(_ owner: GateOwner) async throws {
        try Task.checkCancellation()
        if closed { throw CancellationError() }
        if let holder = refusal(for: owner) { throw GateBusyError(holder: holder) }
        if !admissible(owner, behind: waiters.count) {
            nextID += 1
            let id = nextID
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    waiters.append(Waiter(owner: owner, id: id, continuation: continuation))
                    waiting = waiters.count
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.cancelWaiter(id) }
            }
        } else {
            running[owner, default: 0] += 1
        }
        do {
            try Task.checkCancellation()
            if let last = lastOwner, last != owner, let release = releasers[last] {
                await release()
                try Task.checkCancellation()
            }
        } catch {
            finish(owner)
            throw error
        }
        lastOwner = owner
    }

    /// Remove a cancelled waiter, if it is still waiting, and admit whoever may run now.
    private func cancelWaiter(_ id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiting = waiters.count
        waiter.continuation.resume(throwing: CancellationError())
        wake()
    }

    private func finish(_ owner: GateOwner) {
        running[owner, default: 1] -= 1
        if running[owner] == 0 { running[owner] = nil }
        wake()
        if running.isEmpty {
            let drained = drainWaiters
            drainWaiters = []
            drained.forEach { $0.resume() }
        }
    }

    /// Resume waiters that may now run, and refuse those a lease now blocks.
    private func wake() {
        var index = 0
        while index < waiters.count {
            let waiter = waiters[index]
            if let holder = refusal(for: waiter.owner) {
                waiters.remove(at: index)
                waiter.continuation.resume(throwing: GateBusyError(holder: holder))
            } else if admissible(waiter.owner, behind: index) {
                waiters.remove(at: index)
                running[waiter.owner, default: 0] += 1
                waiter.continuation.resume()
            } else {
                index += 1
            }
        }
        waiting = waiters.count
    }

    /// Run one short operation. Waits for another owner's short work; throws
    /// ``GateBusyError`` without running `body` while another owner holds a lease, and
    /// `CancellationError` without running it when the task is cancelled before its turn.
    public func run<T>(_ owner: GateOwner, _ body: @MainActor () async throws -> T) async throws -> T {
        try await admit(owner)
        defer { finish(owner) }
        return try await body()
    }

    /// Start a long operation. Waits like ``run(_:_:)`` and refuses the same way.
    public func begin(_ activity: GateActivity) async throws -> GateLease {
        try await admit(activity.owner)
        if Task.isCancelled {
            finish(activity.owner)
            throw CancellationError()
        }
        nextID += 1
        let lease = GateLease(id: nextID)
        leases[lease] = activity
        finish(activity.owner)
        return lease
    }

    /// The window closes: refuse every new request with `CancellationError` and drop every
    /// waiting one the same way, so nothing queued runs during teardown. Work already
    /// admitted continues; ``drained()`` waits for it.
    public func close() {
        closed = true
        let dropped = waiters
        waiters = []
        waiting = 0
        dropped.forEach { $0.continuation.resume(throwing: CancellationError()) }
    }

    /// The window opened again: accept requests.
    public func reopen() { closed = false }

    /// Wait until no short operation is running.
    public func drained() async {
        while !running.isEmpty {
            await withCheckedContinuation { drainWaiters.append($0) }
        }
    }

    /// Whether `lease` is still held.
    public func holds(_ lease: GateLease) -> Bool { leases[lease] != nil }

    /// End a long operation. Ending twice does nothing.
    public func end(_ lease: GateLease) {
        guard leases.removeValue(forKey: lease) != nil else { return }
        wake()
    }
}
