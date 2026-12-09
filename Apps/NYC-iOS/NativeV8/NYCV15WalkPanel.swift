import Foundation
import SwiftUI
import UIKit

final class V15WalkPreviewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case working
        case result(V15WalkItinerary)
        case failed(V15WalkFault)
    }

    @Published private(set) var state: State = .idle
    private let queue = DispatchQueue(label: "nyc.v15.walk.preview", qos: .utility)
    private var generation: UInt64 = 0
    private var cancellation: V15WalkCancellation?

    func request(_ plan: V15JourneyPlan, avoidCrossings: Bool,
                 completion: @escaping (V15WalkItinerary?) -> Void) {
        cancel()
        let token = V15WalkCancellation()
        cancellation = token
        let requestID = generation
        state = .working
        completion(nil)
        let directory = Bundle.main.bundleURL.appendingPathComponent("NativeWorld", isDirectory: true)
        queue.async { [weak self] in
            let outcome: State
            do {
                try token.check()
                // Temporary graph only: no second persistent simulation graph.
                let graph = try V15WalkAsset.load(directory: directory, cancellation: token)
                let result = try V15WalkItinerary.build(journey: plan, graph: graph,
                                                        avoidCrossings: avoidCrossings,
                                                        cancellation: token)
                outcome = .result(result)
            } catch let fault as V15WalkFault {
                outcome = .failed(fault)
            } catch {
                outcome = .failed(.missingSource)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == requestID,
                      self.cancellation === token, !token.cancelled else {
                    return
                }
                self.cancellation = nil
                self.state = outcome
                if case .result(let result) = outcome {
                    completion(result)
                } else {
                    completion(nil)
                }
            }
        }
    }

    func cancel() {
        cancellation?.cancel()
        cancellation = nil
        generation &+= 1
        state = .idle
    }

    deinit {
        cancellation?.cancel()
    }
}

struct V15WalkAccessPanel: View {
    let plan: V15JourneyPlan
    let chinese: Bool
    let preview: (V15WalkItinerary?) -> Void
    @StateObject private var model = V15WalkPreviewModel()
    @State private var avoidCrossings = false

    private func tr(_ en: String, _ zh: String) -> String {
        chinese ? zh : en
    }

    private func meters(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < 100_000_000 else {
            return "—"
        }
        return value >= 1000 ? String(format: "%.2f km", value / 1000) :
            "\(Int(value.rounded())) m"
    }

    private func name(_ kind: V15WalkAccess.Kind) -> String {
        switch kind {
        case .departure:
            return tr("Walk to departure", "步行前往起站")
        case .transfer(let index):
            return tr("Transfer \(index)", "换乘 \(index)")
        case .arrival:
            return tr("Walk from final stop", "末站至目的地")
        }
    }

    private func failure(_ fault: V15WalkFault) -> String {
        switch fault {
        case .missingSource:
            return tr("No installed sidewalk source", "未安装人行道数据")
        case .invalidManifest, .incompatibleSource:
            return tr("Source integrity or version mismatch", "资源版本或完整性不匹配")
        case .invalidGeometry, .invalidLink:
            return tr("Source geometry or link rejected", "源几何或连接未通过校验")
        case .budget:
            return tr("Planner budget reached", "资源超出规划器预算")
        case .cancelled:
            return tr("Request cancelled", "请求已取消")
        case .noEndpoint:
            return tr("No nearby sidewalk anchor", "附近没有可用的人行道接驳点")
        case .disconnected:
            return tr("No connected directed path found", "未找到连通的有向步行路线")
        case .searchLimit, .outputLimit:
            return tr("Search or output budget reached", "已达搜索或输出预算")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(tr("Sidewalk connections", "人行道接驳"), systemImage: "figure.walk")
                .font(.caption.bold())
                .foregroundColor(.mint)
            Toggle(tr("Prefer fewer crossings", "优先减少过街"), isOn: $avoidCrossings)
                .font(.caption2)
                .toggleStyle(SwitchToggleStyle(tint: .mint))
            switch model.state {
            case .idle:
                requestButton(tr("Check offline walking paths", "核算离线步行路线"))
            case .working:
                HStack(spacing: 7) {
                    ProgressView()
                    Text(tr("Reading installed track graph…", "正在读取内置步行路网…"))
                        .font(.caption2)
                }
                Button {
                    model.cancel()
                    preview(nil)
                } label: {
                    Text(tr("Cancel walking preview", "取消步行预览"))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(V10HUDButtonStyle())
            case .failed(let fault):
                Text(failure(fault))
                    .font(.caption2)
                    .foregroundColor(.orange)
                requestButton(tr("Retry walking paths", "重新核算步行路线"))
            case .result(let result):
                report(result)
                requestButton(tr("Recalculate walking paths", "重新计算步行路线"))
            }
            Text(tr("Mint: authored sidewalk. Orange: crossing. Dashed gray: unverified endpoint access.",
                    "绿色：原始人行道。橙色：过街。灰色虚线：未验证接驳。"))
                .font(.caption2)
                .foregroundColor(V14ConsoleTheme.muted)
        }
        .padding(7)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityIdentifier("nyc.map.walk.panel")
        .onChange(of: plan) { _ in
            model.cancel()
            preview(nil)
        }
        .onChange(of: avoidCrossings) { _ in
            model.cancel()
            preview(nil)
        }
        .onDisappear {
            model.cancel()
            preview(nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.cancel()
            preview(nil)
        }
    }

    private func requestButton(_ title: String) -> some View {
        Button {
            model.request(plan, avoidCrossings: avoidCrossings, completion: preview)
        } label: {
            Label(title, systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.caption.bold())
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(V10HUDButtonStyle())
        .accessibilityIdentifier("nyc.map.walk.calculate")
    }

    private func report(_ result: V15WalkItinerary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(tr("Connections", "已核算接驳"))
                    .font(.caption2)
                Spacer()
                Text("\(result.routedCount)/\(result.access.count)")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundColor(result.allRouted ? .mint : .orange)
            }
            if let network = result.networkMeters, let connectors = result.connectorMeters,
               let crossings = result.crossingCount {
                Text(tr("Track length", "步行路网长度") + " · " + meters(network))
                    .font(.caption2)
                Text(tr("Unverified endpoint distance", "未验证端点距离") + " · " + meters(connectors))
                    .font(.caption2)
                    .foregroundColor(V14ConsoleTheme.muted)
                Text(tr("Crossing tracks", "过街路段") + " · \(crossings)")
                    .font(.caption2)
            } else {
                Text(tr("Some connections have no checked path; no total walking distance is asserted.",
                        "部分接驳没有已核算路线，暂不提供总步行距离。"))
                    .font(.caption2)
                    .foregroundColor(.orange)
            }
            ForEach(result.access) { access in
                row(access)
            }
        }
        .accessibilityIdentifier("nyc.map.walk.report")
    }

    private func row(_ access: V15WalkAccess) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name(access.kind))
                .font(.caption2.bold())
            switch access.outcome {
            case .sameLocation:
                Text(tr("Same local point", "同一接驳点"))
                    .font(.caption2)
                    .foregroundColor(.mint)
            case .routed(let route):
                Text(meters(route.networkMeters) + " · " +
                     tr("\(route.crossingCount) crossings", "\(route.crossingCount) 段过街"))
                    .font(.caption2)
                if route.connectorMeters > 0.25 {
                    Text(tr("Endpoint access", "端点接驳") + " ≈ " + meters(route.connectorMeters))
                        .font(.caption2)
                        .foregroundColor(V14ConsoleTheme.muted)
                }
            case .unavailable(let fault):
                Text(failure(fault))
                    .font(.caption2)
                    .foregroundColor(.orange)
                Text(tr("Straight-line only", "仅直线估算") + " · " + meters(access.straightMeters))
                    .font(.caption2)
                    .foregroundColor(V14ConsoleTheme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(5)
        .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 5))
        .accessibilityIdentifier("nyc.map.walk.edge.\(access.id)")
    }
}
