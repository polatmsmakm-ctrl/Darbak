import ActivityKit
import Foundation

/// اللي يطلع على شاشة القفل والجزيرة وشاشة كاربلاي
struct DriveActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// رمز اللفة القادمة، فاضي بوضع السواقة بدون وجهة
        var symbol = "", title = "", distance = "", detail = ""
        var hazard = "", hazardSymbol = "", hazardDistance = ""
        var hazardIsCamera = false, over = false
        var limit = 0, limitExact = false
        var eta = "", left = ""
    }
    var destination: String
}
