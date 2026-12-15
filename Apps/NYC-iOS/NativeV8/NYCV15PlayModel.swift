import Foundation
import SwiftUI

final class V15PlayModel: ObservableObject {
    @Published private(set) var snapshot: V15PlaySnapshot?
    @Published private(set) var notice: V15PlayEvent?
    @Published private(set) var error: V15PlayError?
    @Published private(set) var recoveryProposal:V15PlayRecoveryProposal?
    private var recoveryContext:(V15PlayCatalog,V15PlayStore)?
    private var runtime: V15PlayRuntime?
    #if targetEnvironment(simulator)
    private(set) var recoveryDiagnostic:String?
    #endif
    private var feedbackGate=V15PlayFeedbackGate()
    @Published private(set) var feedback:V15PlayFeedback?
    private var attempted = false
    var catalog: V15PlayCatalog? {
        runtime?.catalog
    }

    func configure(landmarks: [V13Landmark]) {
        guard !attempted else{return}
        guard let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else{
            attempted=true;error = .unavailable;return
        }
        configure(landmarks:landmarks,url:root.appendingPathComponent("NYC-Player",isDirectory:true)
            .appendingPathComponent("CityPlay-v1.json"))
    }

    #if targetEnvironment(simulator)
    /// The fixture cannot select a production path, even through arguments.
    func configureSimulatorFixture(landmarks:[V13Landmark],id:UUID,exhausted:Bool=false){
        let url=FileManager.default.temporaryDirectory
            .appendingPathComponent("NYC-Activity-UI-Fixtures",isDirectory:true)
            .appendingPathComponent(id.uuidString,isDirectory:true)
            .appendingPathComponent("fixture.json")
        if exhausted,!FileManager.default.fileExists(atPath:url.path){
            do{
                let catalog=try V15PlayCatalog(landmarks:landmarks)
                let store=V15PlayStore(url:url)
                let fixture=try V15PlayRuntime(catalog:catalog,store:store)
                let singles=catalog.tours.filter{$0.landmarks.count==1}
                guard singles.count>=2,let first=singles[0].landmarks.first else{throw V15PlayError.invalidCatalog}
                _=try fixture.beginTour(singles[0].id)
                _=try fixture.observe(.init(epoch:1,frame:1,x:first.x,z:first.z,speed:0,
                    mode:"walk",indoors:false),paused:false,blocked:false)
                _=try fixture.beginTour(singles[1].id)
                var profile=fixture.profile
                guard profile.activity.wellbeing.applyStatus(100) else{throw V15PlayError.invalidProfile}
                try store.save(profile,catalog:catalog)
            }catch{
                attempted=true
                self.error=(error as? V15PlayError) ?? .protectedSave
                return
            }
        }
        configure(landmarks:landmarks,url:url)
    }
    /// Separate temporary storage. A test seed is never installed into the
    /// ordinary player profile, and a relaunch never reseeds existing data.
    func configureRetailSimulatorFixture(landmarks:[V13Landmark],id:UUID){
        let url=FileManager.default.temporaryDirectory
            .appendingPathComponent("NYC-Retail-UI-Fixtures",isDirectory:true)
            .appendingPathComponent(id.uuidString,isDirectory:true)
            .appendingPathComponent("fixture.json")
        if !FileManager.default.fileExists(atPath:url.path){
            do{
                let catalog=try V15PlayCatalog(landmarks:landmarks)
                let store=V15PlayStore(url:url)
                let fixture=try V15PlayRuntime(catalog:catalog,store:store)
                guard let tour=catalog.tours.first(where:{$0.landmarks.count==1}),
                      let point=tour.landmarks.first else{throw V15PlayError.invalidCatalog}
                _=try fixture.beginTour(tour.id)
                _=try fixture.observe(.init(epoch:1,frame:1,x:point.x,z:point.z,speed:0,mode:"walk",indoors:false),
                    paused:false,blocked:false)
                var profile=fixture.profile
                guard profile.activity.wellbeing.applyStatus(50) else{throw V15PlayError.invalidProfile}
                try store.save(profile,catalog:catalog)
            }catch{
                attempted=true
                self.error=(error as? V15PlayError) ?? .protectedSave
                return
            }
        }
        configure(landmarks:landmarks,url:url)
    }
    #endif

    private func configure(landmarks:[V13Landmark],url:URL){
        guard !attempted else{return}
        attempted=true
        do{
            let catalog=try V15PlayCatalog(landmarks:landmarks)
            let store=V15PlayStore(url:url)
            do {runtime=try V15PlayRuntime(catalog:catalog,store:store)}
            catch V15PlayError.incompatibleActivity {
                recoveryProposal=try store.prepareRecovery(catalog:catalog)
                recoveryContext=(catalog,store)
                throw V15PlayError.incompatibleActivity
            }
            snapshot = runtime?.snapshot
            error = nil
        } catch {
            self.error = (error as? V15PlayError) ?? .protectedSave
        }
    }

    func confirmRecovery(){
        guard runtime==nil,let proposal=recoveryProposal,let (catalog,store)=recoveryContext else{return}
        do{
            _=try store.recover(proposal,catalog:catalog)
            let restored=try V15PlayRuntime(catalog:catalog,store:store)
            runtime=restored
            recoveryProposal=nil
            recoveryContext=nil
            publish(.tourCancelled,runtime:restored)
        }catch{
            self.error=(error as? V15PlayError) ?? .protectedSave
            #if targetEnvironment(simulator)
            let ns=error as NSError
            recoveryDiagnostic="stage=\(store.recoveryStage) domain=\(ns.domain) code=\(ns.code) error=\(String(describing:error))"
            print("V15_PLAY_RECOVERY_ERROR "+(recoveryDiagnostic ?? "unknown"))
            #endif
            // Never silently replace the proposal if the file changed.
            recoveryProposal=nil;recoveryContext=nil
        }
    }

    @discardableResult func observe(_ sample: V13VisitSample, paused: Bool, blocked: Bool)->V15PlayEvent? {
        guard let runtime else { return nil }
        do {
            if let event = try runtime.observe(sample, paused: paused, blocked: blocked) {
                publish(event, runtime: runtime)
                let now=ProcessInfo.processInfo.systemUptime
                let value=V15PlayFeedback(event:event,epoch:sample.epoch,frame:sample.frame,revision:runtime.profile.revision,observedAt:now)
                if feedbackGate.offer(value,scope:sample.epoch,now:now){feedback=feedbackGate.current}
                return event
            }
        } catch {
            self.error = (error as? V15PlayError) ?? .protectedSave
        }
        return nil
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
        switch event{
        case .tourStarted,.replayStarted,.tourCancelled,.tourSuspended,.tourResumed,.activityRestarted:clearFeedback()
        default:break
        }
        snapshot = runtime.snapshot
        notice = event
        error = nil
    }

    func restartActivity(_ proposal:V15PlayRestartProposal){perform{try $0.restartActivity(proposal)}}
    func beginTour(_ id: String) { perform { try $0.beginTour(id) } }
    func beginReplay(_ id:String){perform{try $0.beginReplay(id)}}
    func cancelTour() { perform { try $0.cancelTour() } }
    func setTourSuspended(_ suspended:Bool){perform{try $0.setTourSuspended(suspended)}}
    func commitRetailReview(_ review:V15RetailReview,catalog:V15RetailCatalog)throws->V15RetailCommittedReview{
        guard let runtime else{throw V15RetailError.unavailable}
        let committed=try runtime.commitRetailReview(review,catalog:catalog)
        publish(committed.event,runtime:runtime)
        return committed
    }
    func checkoutRetail(_ quote:V15RetailQuote,catalog:V15RetailCatalog)throws->V15RetailReceipt{
        guard let runtime else{throw V15RetailError.unavailable}
        let receipt=try runtime.checkoutRetail(quote,catalog:catalog)
        publish(.retailPurchased(receipt.total),runtime:runtime)
        return receipt
    }
    func refundRetail(_ id:UInt64,context:V15RetailStockContext,catalog:V15RetailCatalog)throws->V15RetailReceipt{
        guard let runtime else{throw V15RetailError.unavailable}
        let receipt=try runtime.refundRetail(id,context:context,catalog:catalog)
        publish(.retailRefunded(receipt.total),runtime:runtime)
        return receipt
    }
    func useRetail(_ id:String,catalog:V15RetailCatalog)throws{
        guard let runtime else{throw V15RetailError.unavailable}
        try runtime.useRetail(id,catalog:catalog)
        publish(.retailUsed,runtime:runtime)
    }
    func recoverCare(_ sample:V15CareObservation,epoch:UInt64){
        guard let runtime else{return}
        do{if let event=try runtime.recoverCare(sample,now:ProcessInfo.processInfo.systemUptime,epoch:epoch){publish(event,runtime:runtime)}}
        catch{self.error=(error as? V15PlayError) ?? .protectedSave}
    }
    func claimLodgingRest(_ sample:V15LodgingObservation,epoch:UInt64){
        guard let runtime, sample.valid, let id=sample.restID else{return}
        let receipt=V15LodgingRestReceipt(stayID:id,epoch:sample.epoch,
            frame:sample.frame,observedAt:sample.observedAt)
        do{
            if let event=try runtime.claimLodgingRest(receipt,
                now:ProcessInfo.processInfo.systemUptime,currentEpoch:epoch){
                publish(event,runtime:runtime)
            }
        }catch{self.error=(error as? V15PlayError) ?? .protectedSave}
    }
    func clearNotice() { notice = nil }
    func clearFeedback(){feedbackGate.clear();feedback=nil}
    func visibleFeedback(now:Double,scope:UInt64,eligible:Bool)->V15PlayFeedback?{
        feedbackGate.visible(now:now,scope:scope,eligible:eligible)
    }
}

enum V15PlayCopy {
    static func event(_ event: V15PlayEvent, chinese: Bool) -> String {
        switch event {
        case .retailPurchased(let cost):return chinese ? "购买完成 · -\(cost) 积分":"Purchase completed · -\(cost) credits"
        case .retailRefunded(let amount):return chinese ? "已退货 · +\(amount) 积分":"Returned · +\(amount) credits"
        case .careRecovered(let amount):return chinese ? "游戏 HP +"+String(amount):"Game HP +"+String(amount)
        case .gameStatusChanged(let amount):return chinese ? "游戏状态变化 · HP −"+String(amount):"Game status change · HP −"+String(amount)
        case .lodgingRested:return chinese ? "客房休息完成":"Guest room rest complete"
        case .activityRestarted:return chinese ? "活动已重启 · HP 已恢复":"Activity restarted · HP restored"
        case .retailUsed:return chinese ? "游戏状态已恢复":"Game status recovered"
        case .tourStarted: return chinese ? "探索已开始" : "Tour started"
        case .replayStarted:return chinese ? "复游已开始 · 无重复奖励":"Revisit started · no repeat reward"
        case .replayCompleted:return chinese ? "复游完成":"Revisit completed"
        case .tourCancelled: return chinese ? "探索已取消" : "Tour cancelled"
        case .tourSuspended: return chinese ? "探索已暂停，进度保留" : "Tour paused; progress retained"
        case .tourResumed: return chinese ? "继续探索" : "Tour resumed"
        case .stopReached(let index):
            return chinese ? "已到达第 \(index) 站" : "Stop \(index) reached"
        case .tourCompleted(let reward):
            return chinese ? "探索完成 · +\(reward) 积分" : "Tour complete · +\(reward) credits"
        }
    }
    static func error(_ error: V15PlayError, chinese: Bool) -> String {
        switch error {
        case .invalidCatalog: return chinese ? "离线地点目录无效" : "Invalid offline location catalog"
        case .invalidProfile: return chinese ? "活动存档校验失败" : "Activity profile rejected"
        case .incompatibleActivity:
            return chinese ? "存档与当前地图不兼容，已保护原文件" : "Map changed; original save protected"
        case .unavailable: return chinese ? "当前不可用" : "Unavailable"
        case .protectedSave: return chinese ? "存档受保护或写入失败" : "Save protected or write failed"
        case .oversizedSave: return chinese ? "存档大小异常" : "Save size rejected"
        case .revisionLimit: return chinese ? "存档达到版本上限" : "Save revision limit reached"
        }
    }
}
