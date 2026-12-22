import AccessorySetupKit
import Combine
import CoreBluetooth
import UIKit

// Migration must run before the first CBCentralManager in the process.
// This only changes iOS accessory permission. The ring still has to match
// the enrolled hardware on every connection before we can use our key.
final class AccessoryAccess: ObservableObject {
    static let shared = AccessoryAccess()
    @Published private(set) var ready = false
    @Published private(set) var presenting = false
    @Published private(set) var message: String?
    private(set) var peripheral: UUID?
    private var activated = false
    private var attempted = false
    private var active = false
    private var sessionObject: AnyObject?
    private var requestedDiscovery = false
    private var known: UUID? {
        UserDefaults.standard.string(forKey: "knownPeripheral").flatMap(UUID.init(uuidString:))
    }
    private var migrated: Bool {
        known != nil && known?.uuidString == UserDefaults.standard.string(forKey: "accessoryPeripheral")
    }
    var canSync: Bool { ready && !presenting }
    private var usingStandardBluetooth: Bool {
        UserDefaults.standard.bool(forKey: "useStandardBluetooth")
    }

    func useStandardBluetooth(notice: String? = nil) {
        UserDefaults.standard.set(true, forKey: "useStandardBluetooth")
        presenting = false
        ready = true
        message = notice
    }

    func launch() {
        #if targetEnvironment(simulator)
        ready = true
        return
        #else
        if usingStandardBluetooth {
            ready = true
            if BackgroundSync.enabled { BackgroundSync.shared.background() }
            return
        }
        guard #available(iOS 18, *) else {
            ready = true
            if BackgroundSync.enabled { BackgroundSync.shared.background() }
            return
        }
        let session = ASAccessorySession()
        sessionObject = session
        session.activate(on: .main) { [weak self] event in self?.handle(event) }
        #endif
    }

    func foreground(_ isActive: Bool) {
        active = isActive
        if isActive { maybeMigrate() }
    }

    private func maybeMigrate() {
        guard active, activated, !ready, !presenting, !attempted, !migrated,
              let known, BackgroundSync.hardware != nil else { return }
        showPicker(migrating: known)
    }

    func select() {
        guard !presenting else { return }
        if !activated {
            requestedDiscovery = true
            message = "Preparing Bluetooth access…"
            return
        }
        showPicker(migrating: nil)
    }

    private func showPicker(migrating id: UUID?) {
        guard #available(iOS 18, *), let session = sessionObject as? ASAccessorySession,
              active, !presenting else { return }
        attempted = true
        presenting = true
        message = nil
        let descriptor = ASDiscoveryDescriptor()
        descriptor.bluetoothServiceUUID = CBUUID(string: RingID.service)
        let image = Self.ringImage
        let item: ASPickerDisplayItem
        if let id {
            let migration = ASMigrationDisplayItem(name: "Oura Ring", productImage: image, descriptor: descriptor)
            migration.peripheralIdentifier = id
            item = migration
        } else {
            descriptor.supportedOptions = [.bluetoothPairingLE]
            item = ASPickerDisplayItem(name: "Oura Ring", productImage: image, descriptor: descriptor)
        }
        SyncTrace.record(id == nil ? "Accessory picker" : "Migrating saved accessory")
        session.showPicker(for: [item]) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async {
                let ns = error as NSError
                SyncTrace.record("Picker error \(ns.code)")
                self?.presenting = false
                if id == nil {
                    self?.useStandardBluetooth(notice: "Accessory picker unavailable (code \(ns.code)). Using standard Bluetooth scan.")
                } else {
                    self?.message = "Select your existing ring to allow Bluetooth access (code \(ns.code))."
                }
            }
        }
    }

    @available(iOS 18, *)
    private func handle(_ event: ASAccessoryEvent) {
        guard let session = sessionObject as? ASAccessorySession else { return }
        SyncTrace.record("Accessory event \(event.eventType.rawValue) · \(session.accessories.count) accessories")
        switch event.eventType {
        case .activated, .accessoryAdded, .accessoryRemoved, .accessoryChanged, .migrationComplete, .pickerDidDismiss:
            let ids = session.accessories.filter { $0.state == .authorized }.compactMap(\.bluetoothIdentifier)
            let selected = ids.first { $0 == known } ?? ids.first { $0 == peripheral }
            // An explicit picker choice may have an updated Bluetooth ID.
            // Only a successful authenticated foreground sync can persist it.
            peripheral = selected ?? (presenting || known == nil ? ids.first : nil)
            if let peripheral {
                UserDefaults.standard.set(peripheral.uuidString, forKey: "accessoryPeripheral")
            }
            ready = peripheral != nil
            if ready { message = nil }
            if event.eventType == .activated {
                activated = true
                if ready, BackgroundSync.enabled, peripheral == known, !active {
                    BackgroundSync.shared.background()
                }
                if requestedDiscovery && !ready { select() }
                else { maybeMigrate() }
            } else if event.eventType == .migrationComplete || event.eventType == .pickerDidDismiss {
                // Migration-only sheets can finish without picker lifecycle events.
                presenting = false
                if !ready { message = "Select your ring to resume Bluetooth sync." }
            } else if event.eventType == .accessoryRemoved && !ready {
                message = "Ring access was removed. Select the ring to resume sync."
                BackgroundSync.shared.foreground()
            }
        case .invalidated:
            ready = false
            presenting = false
            message = "Reopen RingScope to restore accessory access."
        default: break
        }
    }

    private static var ringImage: UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: 180, height: 120), format: format).image { _ in
            let band = UIBezierPath(ovalIn: CGRect(x: 37, y: 19, width: 106, height: 82))
            band.lineWidth = 20
            UIColor(white: 0.27, alpha: 1).setStroke()
            band.stroke()
            band.lineWidth = 12
            UIColor(white: 0.78, alpha: 1).setStroke()
            band.stroke()
            band.lineWidth = 3
            UIColor.white.setStroke()
            band.stroke()
            UIColor.systemMint.setFill()
            UIBezierPath(ovalIn: CGRect(x: 85, y: 96, width: 10, height: 10)).fill()
        }
    }
}
