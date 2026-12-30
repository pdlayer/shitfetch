import Foundation
import WidgetKit

@main
struct ReloadWidget {
    static func main() {
        WidgetCenter.shared.reloadAllTimelines()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }
}
