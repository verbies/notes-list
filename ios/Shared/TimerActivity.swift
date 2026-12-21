import Foundation
import ActivityKit

/// The focus timer's Live Activity (Lock Screen and Dynamic Island). Shared by the app and the widget extension.
struct TimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String        // task name, or "" for a plain timer
        var start: Date          // when this segment began (end minus its length)
        var end: Date            // when this segment ends, if it keeps running
        var paused: Bool
        var remaining: Double    // seconds left, used while paused
        var total: Double        // seconds in this segment
        var seg: Int             // 1-based task number
        var segs: Int
        var finished: Bool
        var next: String         // next task's name, if any
    }

    var accent: String          // timer theme colors
    var bg: String
    var name: String            // timer theme name
}
