import Foundation
import SwiftUI

final class V15PlayModel: ObservableObject {
    @Published private(set) var snapshot: V15PlaySnapshot?
    @Published private(set) var notice: V15PlayEvent?
    @Published private(set) var error: V15PlayError?
    private var runtime: V15PlayRuntime?
    private var attempted = false
    var catalog: V15PlayCatalog? {
        runtime?.catalog
    }

    func configure(landmarks: [V13Landmark]) {
        guard !attempted else { return }
        attempted = true
        do {
            let catalog = try V15PlayCatalog(landmarks: landmarks)
            guard let root = FileManager.default.urls(for: .applicationSupportDirectory,
                                                      in: .userDomainMask).first else {
                throw V15PlayError.unavailable
            }
            let url = root.appendingPathComponent("NYC-Player", isDirectory: true)
                .appendingPathComponent("CityPlay-v1.json")
            runtime = try V15PlayRuntime(catalog: catalog, store: .init(url: url))
            snapshot = runtime?.snapshot
            error = nil
        } catch {
            self.error = (error as? V15PlayError) ?? .protectedSave
        }
    }

    func observe(_ sample: V13VisitSample, paused: Bool, blocked: Bool) {
        guard let runtime else { return }
        do {
            if let event = try runtime.observe(sample, paused: paused, blocked: blocked) {
                publish(event, runtime: runtime)
            }
        } catch {
            self.error = (error as? V15PlayError) ?? .protectedSave
        }
    }

    private func perform(_ operation: (V15PlayRuntime) throws -> V15PlayEvent) {
        guard let runtime else {
            if error == nil { error = .unavailable }
            return
        }
        do {
            publish(try operation(runtime), runtime: runtime)
        } catch {
            self.error = (error as? V15PlayError) ?? .protectedSave
        }
    }

    private func publish(_ event: V15PlayEvent, runtime: V15PlayRuntime) {
        snapshot = runtime.snapshot
        notice = event
        error = nil
    }

    func beginTour(_ id: String) { perform { try $0.beginTour(id) } }
    func cancelTour() { perform { try $0.cancelTour() } }
    func buy(_ id: String) { perform { try $0.purchase(id) } }
    func equip(_ id: String) { perform { try $0.equip(id) } }
    func startPattern(_ id: String) { perform { try $0.startPattern(id) } }
    func beginAnswer() { perform { try $0.beginPatternAnswer() } }
    func review() { perform { try $0.reviewPattern() } }
    func answer(_ symbol: V15PatternSymbol) { perform { try $0.answerPattern(symbol) } }
    func closePattern() { perform { try $0.closePattern() } }
    func clearNotice() { notice = nil }
}

enum V15PlayCopy {
    static func event(_ event: V15PlayEvent, chinese: Bool) -> String {
        switch event {
        case .tourStarted: return chinese ? "探索已开始" : "Tour started"
        case .tourCancelled: return chinese ? "探索已取消" : "Tour cancelled"
        case .stopReached(let index):
            return chinese ? "已到达第 \(index) 站" : "Stop \(index) reached"
        case .tourCompleted(let reward):
            return chinese ? "探索完成 · +\(reward) 积分" : "Tour complete · +\(reward) credits"
        case .itemPurchased: return chinese ? "收藏品已兑换" : "Collectible redeemed"
        case .equipmentChanged: return chinese ? "展示设置已更新" : "Display updated"
        case .puzzleStarted: return chinese ? "图案挑战已开始" : "Pattern started"
        case .puzzleReview: return chinese ? "重新查看图案" : "Review the pattern"
        case .puzzleCorrect: return chinese ? "正确" : "Correct"
        case .puzzleIncorrect: return chinese ? "再试一次" : "Try again"
        case .puzzleCompleted(let reward):
            return chinese ? "图案完成 · +\(reward) 积分" : "Pattern complete · +\(reward) credits"
        case .puzzleClosed: return chinese ? "图案挑战已关闭" : "Pattern closed"
        }
    }
    static func error(_ error: V15PlayError, chinese: Bool) -> String {
        switch error {
        case .invalidCatalog: return chinese ? "离线地点目录无效" : "Invalid offline location catalog"
        case .invalidProfile: return chinese ? "活动存档校验失败" : "Activity profile rejected"
        case .incompatibleActivity:
            return chinese ? "存档与当前地图不兼容，已保护原文件" : "Map changed; original save protected"
        case .unavailable: return chinese ? "当前不可用" : "Unavailable"
        case .alreadyOwned: return chinese ? "已拥有" : "Already owned"
        case .insufficientCredits: return chinese ? "积分不足" : "Not enough credits"
        case .protectedSave: return chinese ? "存档受保护或写入失败" : "Save protected or write failed"
        case .oversizedSave: return chinese ? "存档大小异常" : "Save size rejected"
        case .revisionLimit: return chinese ? "存档达到版本上限" : "Save revision limit reached"
        }
    }
    static func color(_ code: String) -> Color {
        switch code {
        case "blue": return .blue
        case "mint": return .mint
        case "gold": return .yellow
        case "violet": return .purple
        case "rose": return .pink
        default: return .gray
        }
    }
}
