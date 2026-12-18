import Foundation

/// Explicit composition for one native surface/session. Construct exactly one
/// audio graph owner and simulation owner, sharing the model's session journal.
/// Render resources remain in the coordinator; this is not a second entrypoint.
final class V12RuntimeComposition {
    static let optInAvailable = Bundle.main.object(forInfoDictionaryKey:"NYCRuntimeOptIn") as? Bool == true
    // Immutable for the process, including automatic/manual session rebuilds.
    static let candidateEnabled=V12RuntimeSelection.candidate(
        arguments:ProcessInfo.processInfo.arguments,
        preference:UserDefaults.standard.bool(forKey:V12RuntimeSelection.preferenceKey),
        optInAvailable:optInAvailable)

    let audio:V12CityAudio
    let simulation:V12SimulationHost
    private let journal:V8RuntimeJournal
    private var healthTimer:DispatchSourceTimer?
    init(model:NYCV8PreviewModel){
        journal=model.journal
        let audio=V12CityAudio(journal:model.journal)
        self.audio=audio
        simulation=V12SimulationHost(model:model,audio:audio)
        journal.record("composition",Self.candidateEnabled ? "candidate simulation/audio owners":"legacy draw-driven compatibility")
    }
    func startHealth(onFailure:@escaping(String)->Void){
        guard healthTimer==nil else{return}
        let timer=DispatchSource.makeTimerSource(queue:DispatchQueue(label:"nyc.native.health",qos:.utility))
        timer.schedule(deadline:.now()+1,repeating:1,leeway:.milliseconds(100))
        timer.setEventHandler{[weak self] in
            guard let self else{return}
            let now=ProcessInfo.processInfo.systemUptime
            let gpu=self.journal.checkGPUStall(now:now)
            let sim=self.journal.checkSimulationStall(now:now)
            let io=self.journal.checkIOStall(now:now)
            let proof=self.journal.checkResumeProofStall(now:now)
            let starvation=self.journal.checkRenderStarvation(now:now)
            // Presentation observation gaps are nonterminal. They are
            // separately persisted even when GPU and simulation are healthy.
            if self.journal.checkPresentationGap(now:now){
                V12DiagnosticArchive.shared.submit(self.journal.diagnosticSnapshot())
            }
            guard gpu || sim || io || proof || starvation != nil else{return}
            self.audio.setActive(false)
            V12DiagnosticArchive.shared.submit(self.journal.diagnosticSnapshot())
            let message:String
            if gpu{message="GPU stall: no command completion for 15 active seconds"}
            else if sim{message="Simulation stall: no snapshot progress for 15 active seconds"}
            else if io{message="Streaming IO stall: no completion within 45 active seconds"}
            else if proof{message="Resume proof timeout: no qualifying frame within 30 active seconds"}
            else if starvation == .noDraw{message="Render stall: no draw callback progress for 15 active seconds"}
            else{message="Render stall: draw callbacks without successful GPU submission for 15 active seconds"}
            onFailure(message)
        }
        healthTimer=timer;timer.resume()
    }
    deinit{healthTimer?.cancel();audio.setActive(false)}
}
