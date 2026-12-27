import AppKit

@MainActor
final class InputDeviceMenu: NSObject {
    let item = NSMenuItem(title: "Input Device", action: nil, keyEquivalent: "")
    private let menu = NSMenu()
    private let defaults: UserDefaults
    private static let preference = "inputDevice"
    private(set) var selected: InputDevice?
    private var devices: [InputDevice]?
    private var loading = false
    private var enabled = true
    var choose: ((InputDevice?) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.dictionary(forKey: Self.preference),
           let uid = stored["uid"] as? String, !uid.isEmpty,
           let name = stored["name"] as? String {
            selected = InputDevice(uid: uid, name: name)
        }
        super.init()
        menu.autoenablesItems = false
        item.submenu = menu
        render()
    }

    func select(_ device: InputDevice?) {
        selected = device
        if let device {
            defaults.set(["uid": device.uid, "name": device.name], forKey: Self.preference)
        } else {
            defaults.removeObject(forKey: Self.preference)
        }
        render()
    }

    func refresh(available: Bool) {
        enabled = available
        render()
        guard available, !loading else { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let inputs = InputDevice.available()
            // A menu tracks mouse movement in a separate run loop mode.
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.update(inputs) }
            }
        }
    }

    func update(_ inputs: [InputDevice]) {
        loading = false
        guard inputs != devices else { return }
        devices = inputs
        render()
    }

    private func render() {
        menu.removeAllItems()
        add("System Default", device: nil)
        menu.addItem(.separator())
        guard let devices else {
            menu.addItem(withTitle: "Loading inputs…", action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        if let selected, !devices.contains(where: { $0.uid == selected.uid }) {
            add(selected.name + " (unavailable)", device: selected, available: false)
        }
        for device in devices { add(device.name, device: device) }
        if devices.isEmpty && selected == nil {
            menu.addItem(withTitle: "No inputs found", action: nil, keyEquivalent: "").isEnabled = false
        }
    }

    private func add(_ name: String, device: InputDevice?, available: Bool = true) {
        let option = menu.addItem(withTitle: name, action: #selector(pick(_:)), keyEquivalent: "")
        option.target = self
        option.representedObject = device
        option.isEnabled = enabled && available
        option.state = selected?.uid == device?.uid ? .on : .off
    }

    @objc private func pick(_ sender: NSMenuItem) {
        guard sender.isEnabled else { return }
        choose?(sender.representedObject as? InputDevice)
    }
}
