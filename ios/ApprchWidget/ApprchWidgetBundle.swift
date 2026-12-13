import SwiftUI
import WidgetKit

@main
struct ApprchWidgetBundle: WidgetBundle {
    var body: some Widget {
        HeatmapWidget()
        TaskDoneWidget()
        TaskDoneControl()
    }
}
