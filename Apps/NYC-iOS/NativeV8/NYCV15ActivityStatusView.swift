import SwiftUI

/// Standalone SwiftUI presentation; a scene owner must supply its qualified state.
/// This view never creates progression receipts or mutates the simulation.
struct V15ActivityStatusView: View {
    let state: V15ActivityState
    let target: V15ActivityPoint?
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: "heart.fill").foregroundColor(.red)
                Text("HP").font(.caption.bold())
                Spacer()
                Text("\(state.wellbeing.hp)/100").monospacedDigit()
            }
            ProgressView(value: state.wellbeing.fraction)
                .tint(state.wellbeing.hp <= 25 ? .orange : .green)
                .accessibilityLabel("Gameplay health")
                .accessibilityValue("\(state.wellbeing.hp) percent")
            if state.wellbeing.requiresRestart {
                Label("Restart activity", systemImage: "arrow.counterclockwise")
                    .font(.caption)
            }
            Divider()
            HStack {
                Label("\(state.completed.count)",systemImage:"checkmark.circle")
                Spacer()
                Label("\(state.credits)",systemImage:"star.circle")
            }
            .font(.caption.monospacedDigit())
            if let target = target {
                Text(target.id.replacingOccurrences(of:"-",with:" ").capitalized)
                    .font(.caption)
                    .accessibilityIdentifier("nyc.v15.activity.target")
            }
        }
        .padding(12)
        .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14))
        .accessibilityIdentifier("nyc.v15.activity.status")
    }
}
