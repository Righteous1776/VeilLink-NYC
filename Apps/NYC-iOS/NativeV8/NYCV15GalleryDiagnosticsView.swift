import SwiftUI

struct V15GalleryDiagnosticsView: View {
    let report: V15GalleryTimingReport?
    let chinese: Bool
    @State private var expanded = false
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    Label(tr("Scene diagnostics", "场景诊断"), systemImage: "waveform.path.ecg")
                        .font(.subheadline.bold())
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }
                .frame(minHeight: 36)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("nyc.v15.gallery.diagnostics")
            if expanded {
                if let report {
                    timing(report)
                    Divider()
                    evidence(report)
                    Divider()
                    ownership(report)
                    Text(tr("Pulse statistics measure the UI sampling interval, not display FPS or GPU execution time.",
                            "采样统计表示 UI 更新间隔，不等于屏幕 FPS 或 GPU 执行耗时。"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                } else {
                    Text(tr("Enter the scene to collect diagnostics.", "进入展馆后采集诊断数据。"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private func timing(_ value: V15GalleryTimingReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("Recent UI sampling", "近期 UI 采样"))
                .font(.caption.bold())
                .foregroundColor(.secondary)
            HStack(spacing: 6) {
                metric(tr("Mean", "均值"), format(value.averageMilliseconds))
                metric(tr("P95", "P95"), format(value.p95Milliseconds))
                metric(tr("Max", "峰值"), format(value.maximumMilliseconds))
            }
            HStack {
                Text(tr("Delayed intervals (>50 ms)", "延迟间隔（>50 ms）"))
                Spacer()
                Text("\(value.delayedFrames)/\(value.sampleCount)")
                    .monospacedDigit()
            }
            .font(.caption)
        }
    }

    private func evidence(_ value: V15GalleryTimingReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("GPU command evidence", "GPU 命令完成证据"))
                .font(.caption.bold())
                .foregroundColor(.secondary)
            HStack(spacing: 6) {
                metric(tr("Completed", "通过"), "\(value.completedFrames)")
                metric(tr("Rejected", "拒绝"), "\(value.rejectedFrames)")
                metric(tr("Tick gap", "帧差"), value.renderLag.map { String($0) } ?? "—")
            }
        }
    }

    private func ownership(_ value: V15GalleryTimingReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("Input owner samples", "输入所有权采样"))
                .font(.caption.bold())
                .foregroundColor(.secondary)
            let count = max(1, value.touchSamples + value.controllerSamples + value.neutralSamples)
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    Rectangle().fill(Color.mint)
                        .frame(width: geometry.size.width * CGFloat(value.touchSamples) / CGFloat(count))
                    Rectangle().fill(Color.blue)
                        .frame(width: geometry.size.width * CGFloat(value.controllerSamples) / CGFloat(count))
                    Rectangle().fill(Color.gray.opacity(0.4))
                        .frame(width: geometry.size.width * CGFloat(value.neutralSamples) / CGFloat(count))
                }
                .clipShape(Capsule())
            }
            .frame(height: 7)
            HStack(spacing: 12) {
                legend(tr("Touch", "触控"), value.touchSamples, .mint)
                legend(tr("Pad", "手柄"), value.controllerSamples, .blue)
                legend(tr("Idle", "空闲"), value.neutralSamples, .gray)
            }
            .font(.caption2)
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.subheadline.monospacedDigit().bold())
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func legend(_ title: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title + " \(count)")
        }
    }

    private func format(_ value: Double) -> String {
        String(format: "%.1f ms", value)
    }
}
