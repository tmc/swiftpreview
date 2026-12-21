import SwiftUI

struct QueueRows: View {
    @WorkbenchValue("count") var count = 1
    @WorkbenchValue("selection") var selection = 1

    var body: some View {
        VStack(alignment: .leading) {
            Text("\(count) queued").font(.headline)
            if count == 0 { Text("All caught up").foregroundStyle(.secondary) }
            ForEach(0..<count, id: \.self) { i in
                Label("Job \(i + 1)", systemImage: i + 1 == selection ? "checkmark.circle.fill" : "circle")
            }
        }
    }
}
#Preview("Jobs") { QueueRows() }
