import Foundation

enum ScheduledJobTiming: String, Codable, CaseIterable, Identifiable, Sendable {
    case scheduled
    case cron
    case manual

    var id: Self { self }

    var title: String {
        switch self {
        case .scheduled: "Scheduled Job"
        case .cron: "Cron Job"
        case .manual: "Saved Workflow"
        }
    }

    var systemImage: String {
        switch self {
        case .scheduled: "clock"
        case .cron: "repeat"
        case .manual: "bookmark"
        }
    }
}
