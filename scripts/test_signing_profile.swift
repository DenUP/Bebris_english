import Foundation

@main
struct SigningProfileTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let date = now.addingTimeInterval(4 * 86400)
        let xml = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": date], format: .xml, options: 0)
        var wrapped = Data([0x30, 0x82, 0xff, 0x00])
        wrapped.append(xml)
        wrapped.append(Data([0xff, 0x30, 0x00]))
        precondition(SigningProfile.expiration(in: wrapped) == date)
        precondition(SigningProfile.expiration(in: Data("invalid".utf8)) == nil)
        let bad = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": "tomorrow"], format: .xml, options: 0)
        precondition(SigningProfile.expiration(in: bad) == nil)
        let missing = try PropertyListSerialization.data(fromPropertyList: ["Other": date], format: .xml, options: 0)
        precondition(SigningProfile.expiration(in: missing) == nil)
        precondition(SigningProfile.remaining(expiration: date, now: now) == "Осталось 4 дн.")
        precondition(SigningProfile.remaining(expiration: now.addingTimeInterval(86400), now: now) == "Осталось 24 ч")
        precondition(SigningProfile.remaining(expiration: now.addingTimeInterval(1800), now: now) == "Осталось менее часа")
        precondition(SigningProfile.remaining(expiration: now, now: now) == "Срок подписи истёк")
        precondition(SigningProfile.reminderOffsets == [172800, 86400, 10800])
        print("SigningProfile: 9 checks passed")
    }
}
