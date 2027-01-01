import AppKit
import Carbon

@main
struct QuickStartTests {
    static func main() throws {
        let domain = "OptionD.guide.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: root)
        }
        func event(_ code: AEKeyword?) -> NSAppleEventDescriptor {
            let e = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
            if let code {
                e.setParam(NSAppleEventDescriptor(enumCode: code), forKeyword: AEKeyword(keyAEPropData))
            }
            return e
        }
        func offer(_ code: AEKeyword? = nil, used: Bool = false) -> Bool {
            GuidePolicy.shouldOffer(background: GuidePolicy.background(event(code)), alreadyUsed: used,
                                    defaults: defaults, root: root)
        }
        precondition(!offer(AEKeyword(keyAELaunchedAsLogInItem)))
        precondition(!offer(AEKeyword(keyAELaunchedAsServiceItem)))
        precondition(!offer(used: true))
        precondition(offer())
        precondition(!FileManager.default.fileExists(atPath: root.path))
        defaults.set(true, forKey: GuidePolicy.seenKey)
        precondition(!offer())
        defaults.removeObject(forKey: GuidePolicy.seenKey)
        let reading = root.appendingPathComponent("Reading")
        try FileManager.default.createDirectory(at: reading, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: reading.appendingPathComponent("查词自动收录.json"))
        precondition(!offer())
        print("Quick start checks passed for fresh launches, upgrades, login, services, active lookups and dismissal.")
    }
}
