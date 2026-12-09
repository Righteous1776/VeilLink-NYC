import SwiftUI

struct V15GalleryPreferencesView: View {
    @Binding var value: V15GalleryPreferences
    let chinese: Bool
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(tr("Experience settings", "体验设置"), systemImage: "slider.horizontal.3")
                .font(.headline)
            motion
            sound
            controls
            accessibility
            Button(tr("Restore defaults", "恢复默认")) { value = .init() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("nyc.v15.gallery.preferences.reset")
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private var motion: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(tr("Decorative animation", "装饰动画")).font(.subheadline.bold())
            Picker(tr("Motion", "动画"), selection: $value.motion) {
                Text(tr("Full", "完整")).tag(V15GalleryMotionMode.full)
                Text(tr("Gentle", "轻柔")).tag(V15GalleryMotionMode.gentle)
                Text(tr("Still", "静止")).tag(V15GalleryMotionMode.still)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("nyc.v15.gallery.preferences.motion")
            Text(tr("Changes exhibit ornaments only, not movement or progression.",
                    "仅改变展品装饰动画，不改变移动与玩法进度。"))
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    private var sound: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Gallery audio", "展馆音频")).font(.subheadline.bold())
            Picker(tr("Sound mode", "音效模式"), selection: $value.sound) {
                Text(tr("Silent", "静音")).tag(V15GallerySoundMode.silent)
                Text(tr("Effects", "音效")).tag(V15GallerySoundMode.effects)
                Text(tr("Immersive", "环境")).tag(V15GallerySoundMode.immersive)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("nyc.v15.gallery.preferences.sound")
            V15GallerySettingSlider(title: tr("Effects", "交互音量"),
                                    value: $value.effectsVolume, range: 0...1,
                                    enabled: value.sound.effects)
            V15GallerySettingSlider(title: tr("Ambience", "环境音量"),
                                    value: $value.ambienceVolume, range: 0...1,
                                    enabled: value.sound.ambient)
            Toggle(tr("Haptic feedback", "触觉反馈"), isOn: $value.haptics)
                .font(.caption).tint(.mint)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Controls", "控制")).font(.subheadline.bold())
            V15GallerySettingSlider(title: tr("Sensitivity", "灵敏度"),
                                    value: $value.inputSensitivity, range: 0.5...1.5,
                                    enabled: true)
            Toggle(tr("Invert vertical control", "反转升降方向"), isOn: $value.invertHeight)
                .font(.caption).tint(.mint)
            Toggle(tr("Show exhibit guide", "显示展品指引"), isOn: $value.showGuide)
                .font(.caption).tint(.mint)
        }
    }

    private var accessibility: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(tr("Accessibility", "辅助功能")).font(.subheadline.bold())
            Toggle(tr("Interaction captions", "交互字幕"), isOn: $value.showCaptions)
                .font(.caption).tint(.mint)
            Toggle(tr("High contrast HUD", "高对比度 HUD"), isOn: $value.highContrast)
                .font(.caption).tint(.mint)
        }
    }
}

private struct V15GallerySettingSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let enabled: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text("\(Int(value * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.mint)
            }
            Slider(value: $value, in: range, step: 0.05)
                .tint(.mint)
                .disabled(!enabled)
                .accessibilityLabel(title)
        }
        .opacity(enabled ? 1 : 0.45)
    }
}

struct V15GalleryGuideCard: View {
    let target: V15GalleryGuideTarget?
    let chinese: Bool
    let highContrast: Bool
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    var body: some View {
        Group {
            if let target {
                HStack(spacing: 10) {
                    Image(systemName: "location.north.line")
                        .font(.title2)
                        .rotationEffect(.radians(target.direction))
                        .foregroundColor(.mint)
                        .frame(width: 44, height: 44)
                        .background(Color.mint.opacity(0.12), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("Next exhibit", "下一展品")).font(.caption2).foregroundColor(.secondary)
                        Text(chinese ? target.exhibit.chinese : target.exhibit.title)
                            .font(.subheadline.bold())
                        Text(bearing(target) + " · " + String(format: "%.1f", target.distance) +
                             tr(" units", " 游戏单位"))
                            .font(.caption.monospacedDigit())
                        if abs(target.heightDifference) > 0.6 {
                            Label(target.heightDifference > 0 ? tr("Above", "上方") : tr("Below", "下方"),
                                  systemImage: target.heightDifference > 0 ? "arrow.up" : "arrow.down")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Label(tr("All exhibits collected", "所有展品已收藏"), systemImage: "checkmark.seal.fill")
                    .foregroundColor(.mint).font(.subheadline.bold())
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highContrast ? Color.black : Color.white.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("nyc.v15.gallery.guide")
    }

    private func bearing(_ target: V15GalleryGuideTarget) -> String {
        switch target.bearing {
        case "ahead": return tr("Ahead", "前方")
        case "behind": return tr("Behind", "后方")
        case "left": return tr("Left", "左侧")
        default: return tr("Right", "右侧")
        }
    }
}

struct V15GalleryAwardShelf: View {
    let progress: [V15GalleryAwardProgress]
    let chinese: Bool
    @State private var expanded = false
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    Label(tr("Achievements", "展馆成就"), systemImage: "rosette")
                        .font(.subheadline.bold())
                    Spacer()
                    Text("\(progress.filter { $0.unlocked }.count)/\(progress.count)")
                        .font(.caption.monospacedDigit())
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .frame(minHeight: 36)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("nyc.v15.gallery.achievements")
            if expanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(progress) { item in
                        award(item)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private func award(_ item: V15GalleryAwardProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: item.award.symbol)
                    .font(.title3)
                    .foregroundColor(item.unlocked ? .mint : .secondary)
                Spacer()
                Image(systemName: item.unlocked ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundColor(item.unlocked ? .mint : .secondary)
            }
            Text(chinese ? item.award.chinese : item.award.title)
                .font(.caption.bold())
            ProgressView(value: item.fraction).tint(.mint)
            Text("\(min(item.count,item.total))/\(item.total)")
                .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("nyc.v15.gallery.award." + item.id)
    }
}

struct V15GalleryCaptionView: View {
    let event: V15GalleryCueEvent
    let chinese: Bool
    let highContrast: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundColor(.mint)
            Text(chinese ? event.cue.chinese : event.cue.title)
                .font(.caption.bold()).foregroundColor(.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.black.opacity(highContrast ? 1 : 0.72), in: Capsule())
        .accessibilityIdentifier("nyc.v15.gallery.caption")
    }
    private var symbol: String {
        switch event.cue {
        case .complete, .collect: return "checkmark.seal"
        case .approach: return "location"
        case .entrance, .returnHome: return "door.left.hand.open"
        case .unavailable: return "info.circle"
        }
    }
}
