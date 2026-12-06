import Foundation
import AVFoundation

/// One serial owner for AVAudioEngine; scoped coalesced state and transient mailbox.
/// Audio failures never change game readiness. No mic, network, or background mode.
final class V12CityAudio {
    private final class Voice {
        let node=AVAudioPlayerNode()
        let pitch=AVAudioUnitVarispeed()
        let spatial=AVAudioMixerNode()
        var id:UInt64?
        var kind:V13SourceKind?
    }
    private let queue=DispatchQueue(label:"nyc.audio.control",qos:.utility)
    private let lock=NSLock()
    private var exchange=V12AudioExchange()
    private var scheduled=false
    private var retired=false
    private var interrupted=false
    private var engine:AVAudioEngine?
    private var environment:AVAudioEnvironmentNode?
    private var motors:[Voice]=[]
    private var sourceBuffers:[V13SourceKind:AVAudioPCMBuffer]=[:]
    private var player:Voice?
    private var rotor:Voice?
    private var beds:[AVAudioPlayerNode]=[]
    private var foot:AVAudioPlayerNode?
    private var musicNode:AVAudioPlayerNode?
    private var footBuffer:AVAudioPCMBuffer?
    private var tokens:[NSObjectProtocol]=[]
    private var failed=false
    private let journal:V8RuntimeJournal
    init(journal:V8RuntimeJournal){
        self.journal=journal
        let center=NotificationCenter.default
        tokens.append(center.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:nil){[weak self] note in
            guard let self,let type=note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else{return}
            let ended=type==AVAudioSession.InterruptionType.ended.rawValue
            let options=note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            self.queue.async{[weak self] in
                guard let self else{return}
                self.interrupted = !ended || options & AVAudioSession.InterruptionOptions.shouldResume.rawValue == 0
                self.lock.lock();self.exchange.discard();self.lock.unlock()
                if self.interrupted {self.teardown()}
                else if self.isWanted {self.failed=false;self.startIfNeeded()}
                self.publishDeviceAudio()
            }
        })
        // Route capability is diagnostic, not a hardware-name whitelist.
        for name in [AVAudioSession.routeChangeNotification,AVAudioSession.spatialPlaybackCapabilitiesChangedNotification] {
            tokens.append(center.addObserver(forName:name,object:nil,queue:nil){[weak self] _ in
                self?.queue.async{[weak self] in
                    guard let self else{return}
                    if let env=self.environment,self.isWanted{self.configureSpatial(env)}
                    self.publishDeviceAudio()
                }
            })
        }
        tokens.append(center.addObserver(forName:AVAudioSession.mediaServicesWereResetNotification,object:nil,queue:nil){[weak self] _ in
            self?.queue.async{[weak self] in
                guard let self else{return}
                self.lock.lock();self.exchange.discard();self.lock.unlock()
                self.teardown();self.failed=false
                if self.isWanted && !self.interrupted {self.startIfNeeded()}
            }
        })
    }
    deinit {
        for token in tokens{NotificationCenter.default.removeObserver(token)}
        engine?.stop()
    }
    private var isWanted:Bool{
        lock.lock();let active=exchange.active && !retired,epoch=exchange.epoch;lock.unlock()
        return active && journal.accepts(epoch)
    }
    func setActive(_ value:Bool,epoch requested:UInt64?=nil){
        let epoch=requested ?? journal.scope()
        // Never authorize old-session sound after a lifecycle transition.
        let desired=value && journal.accepts(epoch)
        lock.lock()
        guard !retired else{lock.unlock();return}
        let changed=exchange.setActive(desired,epoch:epoch)
        lock.unlock()
        guard changed else{return}
        queue.async{[weak self] in
            guard let self else{return}
            if self.isWanted {self.failed=false;self.startIfNeeded()}
            else {self.teardown()}
        }
    }
    func submit(_ frame:V12AudioFrame,epoch requested:UInt64?=nil){
        let epoch=requested ?? journal.scope()
        guard journal.accepts(epoch) else{return}
        lock.lock()
        guard !retired,exchange.submit(frame,epoch:epoch,now:ProcessInfo.processInfo.systemUptime) else{lock.unlock();return}
        guard !scheduled else{lock.unlock();return}
        scheduled=true;lock.unlock()
        queue.async{[weak self] in self?.drain()}
    }
    func submitContact(gain:Float,receipt:UInt64,epoch:UInt64,encodedAt:Double){
        guard journal.accepts(epoch) else{return}
        lock.lock()
        guard !retired,exchange.submitContact(gain:gain,receipt:receipt,epoch:epoch,encodedAt:encodedAt,now:ProcessInfo.processInfo.systemUptime) else{lock.unlock();return}
        guard !scheduled else{lock.unlock();return}
        scheduled=true;lock.unlock()
        queue.async{[weak self] in self?.drain()}
    }
    func retire(epoch:UInt64){
        lock.lock();retired=true;_ = exchange.setActive(false,epoch:epoch);exchange.discard();lock.unlock()
        queue.async{[self] in
            teardown()
            _ = journal.acknowledgeRetirement(.audio,epoch:epoch)
        }
    }
    private func drain(){
        lock.lock()
        let packet=exchange.take(now:ProcessInfo.processInfo.systemUptime)
        scheduled=false;lock.unlock()
        guard !interrupted,let packet,journal.accepts(packet.epoch),isWanted else{return}
        let frame=packet.frame
        let effects=V14AudioPreferences.effects
        startIfNeeded()
        guard engine?.isRunning==true,let environment,journal.accepts(packet.epoch),isWanted else{return}
        // Relative listener coordinates avoid large city-coordinate precision loss.
        environment.listenerPosition=AVAudio3DPoint(x:0,y:0,z:0)
        environment.listenerVectorOrientation=AVAudio3DVectorOrientation(
            forward:AVAudio3DVector(x:-sin(frame.yaw),y:0,z:-cos(frame.yaw)),
            up:AVAudio3DVector(x:0,y:1,z:0))
        let ids=Set(frame.voices.map{$0.key})
        for v in motors where v.id.map({!ids.contains($0)}) ?? false {v.id=nil;v.kind=nil;v.node.volume=0;v.node.stop()}
        for s in frame.voices {
            guard let voice=motors.first(where:{$0.id==s.key}) ?? motors.first(where:{$0.id==nil}),let buffer=sourceBuffers[s.kind] else{continue}
            if voice.id != s.key || voice.kind != s.kind{voice.node.stop();voice.node.scheduleBuffer(buffer,at:nil,options:.loops,completionHandler:nil);voice.node.play()}
            voice.id=s.key;voice.kind=s.kind;voice.spatial.position=AVAudio3DPoint(x:s.x,y:s.y,z:s.z)
            voice.node.volume=s.gain*effects
            voice.pitch.rate=s.rate
        }
        player?.node.volume=frame.playerKind==1 ? frame.playerGain*effects:0
        player?.pitch.rate=frame.playerRate
        rotor?.node.volume=frame.playerKind==2 ? frame.playerGain*effects:0
        rotor?.pitch.rate=0.95+frame.playerRate*0.08
        if beds.count==4{beds[0].volume=frame.wind*effects;beds[1].volume=frame.rain*effects;beds[2].volume=frame.traffic*effects;beds[3].volume=frame.roomGain*effects}
        musicNode?.volume=V14AudioPreferences.music*0.45
        if packet.step>0,let foot,let footBuffer {
            foot.volume=packet.step*effects
            foot.scheduleBuffer(footBuffer,at:nil,options:.interrupts,completionHandler:nil)
            if !foot.isPlaying {foot.play()}
        }
    }
    private func publishDeviceAudio(){
        let outputs=AVAudioSession.sharedInstance().currentRoute.outputs
        var tracking=false
        if #available(iOS 18.0, *){
            #if !targetEnvironment(simulator)
            tracking=environment?.isListenerHeadTrackingEnabled == true
            #endif
        }
        journal.deviceTrace.audio(.init(epoch:journal.scope(),outputTypes:outputs.map{$0.portType.rawValue},routeSpatial:outputs.contains{$0.isSpatialAudioEnabled},headTrackingRequested:tracking,engineRunning:engine?.isRunning==true,wanted:isWanted,interrupted:interrupted))
    }
    private func teardown(){
        engine?.stop();engine=nil;environment=nil;motors=[];sourceBuffers=[:];player=nil;rotor=nil;beds=[];foot=nil;footBuffer=nil;musicNode=nil
        publishDeviceAudio()
    }
    private func configureSpatial(_ env:AVAudioEnvironmentNode){
        let capable=AVAudioSession.sharedInstance().currentRoute.outputs.contains{$0.isSpatialAudioEnabled}
        // Apple's native environment node adds head pose to the game's listener
        // orientation. Do not read raw headphone motion or apply a second rotation.
        if #available(iOS 18.0, *) {
            #if !targetEnvironment(simulator)
            env.isListenerHeadTrackingEnabled=true
            journal.record("spatialAudio","routeSpatial=\(capable) headPoseRequested=true; requires signed entitlement and compatible output")
            #else
            journal.record("spatialAudio","simulator; head pose not requested")
            #endif
        }else{
            journal.record("spatialAudio","routeSpatial=\(capable) fixed HRTF fallback")
        }
    }
    private func startIfNeeded(){
        guard isWanted,!interrupted,!failed,engine?.isRunning != true else{return}
        do {
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.ambient,mode:.default,options:[])
            try session.setActive(true)
            if let engine {try engine.start();if let environment{configureSpatial(environment)};publishDeviceAudio();return}
            let graph=AVAudioEngine(),env=AVAudioEnvironmentNode()
            guard let format=AVAudioFormat(standardFormatWithSampleRate:Double(V12AudioWave.rate),channels:1) else{throw AudioError.format}
            var buffers:[V12AudioWave:AVAudioPCMBuffer]=[:]
            for kind in V12AudioWave.allCases {
                let samples=kind.samples()
                guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count)),let channel=buffer.floatChannelData?[0] else{throw AudioError.format}
                buffer.frameLength=AVAudioFrameCount(samples.count)
                samples.withUnsafeBufferPointer{if let p=$0.baseAddress{channel.update(from:p,count:$0.count)}}
                buffers[kind]=buffer
            }
            graph.attach(env);graph.connect(env,to:graph.mainMixerNode,format:nil)
            env.distanceAttenuationParameters.distanceAttenuationModel = .inverse
            env.distanceAttenuationParameters.referenceDistance=5
            env.distanceAttenuationParameters.maximumDistance=180
            env.distanceAttenuationParameters.rolloffFactor=1.15
            func motor(_ kind:V12AudioWave)->Voice{
                let voice=Voice();graph.attach(voice.node);graph.attach(voice.pitch)
                graph.connect(voice.node,to:voice.pitch,format:format)
                graph.connect(voice.pitch,to:graph.mainMixerNode,format:format)
                voice.node.volume=0
                voice.node.scheduleBuffer(buffers[kind]!,at:nil,options:.loops,completionHandler:nil)
                return voice
            }
            sourceBuffers=[.car:buffers[.engine]!,.bus:buffers[.bus]!,.pedestrian:buffers[.pedestrian]!]
            for _ in 0..<6 {
                let voice=Voice();graph.attach(voice.node);graph.attach(voice.pitch)
                graph.connect(voice.node,to:voice.pitch,format:format)
                graph.attach(voice.spatial)
                graph.connect(voice.pitch,to:voice.spatial,format:format)
                graph.connect(voice.spatial,to:env,format:format)
                voice.spatial.renderingAlgorithm = .HRTF
                voice.node.volume=0
                motors.append(voice)
            }
            player=motor(.engine);rotor=motor(.rotor)
            for kind:V12AudioWave in [.wind,.rain,.traffic,.room]{
                let node=AVAudioPlayerNode();graph.attach(node);graph.connect(node,to:graph.mainMixerNode,format:format)
                node.volume=0;node.scheduleBuffer(buffers[kind]!,at:nil,options:.loops,completionHandler:nil);beds.append(node)
            }
            let music=AVAudioPlayerNode();graph.attach(music);graph.connect(music,to:graph.mainMixerNode,format:format)
            music.volume=0;music.scheduleBuffer(buffers[.music]!,at:nil,options:.loops,completionHandler:nil);musicNode=music
            let foot=AVAudioPlayerNode();graph.attach(foot);graph.connect(foot,to:graph.mainMixerNode,format:format)
            self.foot=foot;footBuffer=buffers[.footstep]
            graph.mainMixerNode.outputVolume=0.55
            configureSpatial(env)
            graph.prepare();try graph.start()
            player?.node.play();rotor?.node.play();music.play();for b in beds{b.play()}
            engine=graph;environment=env;publishDeviceAudio()
            journal.record("audio","offline graph ready motors=6 beds=4 player=2 footsteps=1")
        }catch{
            teardown();failed=true;journal.record("audio","disabled: "+error.localizedDescription)
        }
    }
    private enum AudioError:Error{case format}
}
