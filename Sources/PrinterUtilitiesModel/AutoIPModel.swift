import Foundation
import POSTestCore
import PrinterKit

/// Auto Set IP's sheet: the search results, the device chosen and the values typed for it.
/// A new search clears the choice and every field filled from it, so a Save or Test Print
/// can never use a device or address from an earlier search.
@MainActor public final class AutoIPModel: ObservableObject {
    @Published public private(set) var devices: [AutoIPDevice] = []
    @Published public var selection: AutoIPDevice.ID? { didSet { if selection != oldValue { fill() } } }
    @Published public private(set) var searching = false
    @Published public var ip = ""
    @Published public var mask = ""
    @Published public var gateway = ""
    @Published public var dhcp = false
    private unowned let pos: POSAppModel
    /// Tags each search; a result from an earlier one is dropped.
    private var generation = 0

    init(pos: POSAppModel) { self.pos = pos }

    /// The device chosen in the table.
    public var selected: AutoIPDevice? { devices.first { $0.id == selection } }

    /// Broadcast a search from the interface chosen now. Reports the count in the status line.
    public func search() async {
        generation += 1
        let run = generation
        devices = []
        selection = nil
        clearFields()
        searching = true
        defer { if run == generation { searching = false } }
        do {
            let interface = try pos.chosenInterface()
            let found = try await AutoIP.search(exchange: pos.dispatch.datagrams(interface))
            guard run == generation else { return }
            devices = found
            pos.status = String(format: L("%lld printers found"), Int64(found.count))
        } catch {
            if run == generation { pos.report(error) }
        }
    }

    /// Fix Save for the device chosen and the values typed now.
    public func prepareSave() -> PrinterOperation? {
        guard let device = selected else {
            pos.report(POSError.noDeviceSelected)
            return nil
        }
        return pos.prepareAutoIPSave(device: device, ip: ip, mask: mask, gateway: gateway, dhcp: dhcp)
    }

    /// Fix Test Print for the address typed now.
    public func prepareTestPrint(chinese: Bool) -> PrinterOperation? {
        pos.prepareAutoIPTestPrint(ip: ip, chinese: chinese)
    }

    private func fill() {
        guard let device = selected else { return clearFields() }
        ip = device.ip.description
        mask = device.mask.description
        gateway = device.gateway.description
        dhcp = device.dhcp
    }

    private func clearFields() {
        ip = ""
        mask = ""
        gateway = ""
        dhcp = false
    }
}
