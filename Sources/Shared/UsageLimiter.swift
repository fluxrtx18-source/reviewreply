import Foundation

/// Free tier: one successful generation per calendar day in the device time zone (K7).
/// The day stamp is written only after a reply succeeded, so a failed generation costs nothing.
struct UsageLimiter {
    let defaults: UserDefaults
    let calendar: Calendar

    init(defaults: UserDefaults = AppGroup.defaults, calendar: Calendar = .autoupdatingCurrent) {
        self.defaults = defaults
        self.calendar = calendar
    }

    func canGenerate(isPro: Bool, now: Date = .now) -> Bool {
        isPro || defaults.string(forKey: AppGroup.Key.lastFreeReplyDay) != dayStamp(now)
    }

    func recordSuccess(now: Date = .now) {
        defaults.set(dayStamp(now), forKey: AppGroup.Key.lastFreeReplyDay)
    }

    private func dayStamp(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}
