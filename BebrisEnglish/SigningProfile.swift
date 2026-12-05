import Foundation

// Best-effort extraction of the XML plist inside Apple's CMS profile.
// This displays metadata only; iOS remains responsible for signature validation.
enum SigningProfile {
    static func expiration(in data: Data) -> Date? {
        let start = Data("<?xml".utf8)
        let end = Data("</plist>".utf8)
        guard let a = data.range(of: start),
              let b = data.range(of: end, in: a.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: a.lowerBound..<b.upperBound), options: [], format: nil),
              let values = plist as? [String: Any],
              let date = values["ExpirationDate"] as? Date else { return nil }
        return date
    }

    static func installedExpiration(bundle: Bundle = .main) -> Date? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return expiration(in: data)
    }

    static let reminderOffsets: [TimeInterval] = [48 * 3600, 24 * 3600, 3 * 3600]

    static func remaining(expiration: Date, now: Date) -> String {
        let seconds = expiration.timeIntervalSince(now)
        if seconds <= 0 { return "Срок подписи истёк" }
        if seconds <= 3600 { return "Осталось менее часа" }
        if seconds <= 86400 { return "Осталось \(Int(ceil(seconds / 3600))) ч" }
        return "Осталось \(Int(ceil(seconds / 86400))) дн."
    }
}
