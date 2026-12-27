import AppKit

@MainActor
final class ShortcutMenu: NSObject {
    let item = NSMenuItem(title: "Change Shortcut", action: nil, keyEquivalent: "")
    private let functions = NSMenuItem(title: "Function Keys", action: nil, keyEquivalent: "")
    private var options: [NSMenuItem] = []
    var choose: ((TriggerKey) -> Void)?

    override init() {
        super.init()
        let menu = NSMenu()
        item.submenu = menu
        add(TriggerKey.modifiers, to: menu)
        menu.addItem(.separator())
        menu.addItem(functions)
        let submenu = NSMenu()
        functions.submenu = submenu
        add(TriggerKey.functionKeys, to: submenu)
    }

    private func add(_ keys: [TriggerKey], to menu: NSMenu) {
        menu.autoenablesItems = false
        for key in keys {
            let option = menu.addItem(withTitle: key.title, action: #selector(selectKey(_:)), keyEquivalent: "")
            option.tag = key.code
            option.target = self
            options.append(option)
        }
    }

    func update(selected: TriggerKey, available: Bool) {
        for option in options {
            option.state = option.tag == selected.code ? .on : .off
            option.isEnabled = available
        }
        functions.state = selected.isFunctionKey ? .on : .off
    }

    @objc private func selectKey(_ sender: NSMenuItem) {
        guard let key = TriggerKey.lookup(sender.tag) else { return }
        choose?(key)
    }
}
