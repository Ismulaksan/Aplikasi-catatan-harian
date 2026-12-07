import Foundation

/// Recurrence rule for tasks and events (subset of RFC 5545 that covers the product requirements).
public struct RecurrenceRule: Codable, Hashable, Sendable {
    public enum Frequency: String, Codable, CaseIterable, Sendable {
        case daily, weekdays, weekly, monthly, yearly
    }

    public var frequency: Frequency
    public var interval: Int
    public var endDate: Date?

    public init(frequency: Frequency, interval: Int = 1, endDate: Date? = nil) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.endDate = endDate
    }

    /// Next occurrence strictly after `date`. Returns nil if the rule has ended.
    public func nextOccurrence(after date: Date, calendar: Calendar) -> Date? {
        var next: Date?
        switch frequency {
        case .daily:
            next = calendar.date(byAdding: .day, value: interval, to: date)
        case .weekly:
            next = calendar.date(byAdding: .weekOfYear, value: interval, to: date)
        case .monthly:
            next = calendar.date(byAdding: .month, value: interval, to: date)
        case .yearly:
            next = calendar.date(byAdding: .year, value: interval, to: date)
        case .weekdays:
            var candidate = date
            repeat {
                guard let d = calendar.date(byAdding: .day, value: 1, to: candidate) else { return nil }
                candidate = d
            } while calendar.isDateInWeekend(candidate)
            next = candidate
        }
        guard let result = next else { return nil }
        if let end = endDate, result > end { return nil }
        return result
    }

    public func title(_ lang: AppLanguage) -> String {
        let id = lang == .indonesian
        let n = interval
        switch frequency {
        case .daily: return n == 1 ? (id ? "Setiap hari" : "Every day") : (id ? "Setiap \(n) hari" : "Every \(n) days")
        case .weekdays: return id ? "Setiap hari kerja" : "Every weekday"
        case .weekly: return n == 1 ? (id ? "Setiap minggu" : "Every week") : (id ? "Setiap \(n) minggu" : "Every \(n) weeks")
        case .monthly: return n == 1 ? (id ? "Setiap bulan" : "Every month") : (id ? "Setiap \(n) bulan" : "Every \(n) months")
        case .yearly: return n == 1 ? (id ? "Setiap tahun" : "Every year") : (id ? "Setiap \(n) tahun" : "Every \(n) years")
        }
    }
}
