// Native-issued request scope and token; never manufacture visual or completion
// evidence. Adapter requires a completed, current readback + matching snapshot.
export function buildProofPacket(ledger,request,snapshot,simulationTick) {
  const f=ledger.frame, pixels=ledger.sample;
  if(!f||!pixels||f.visualEvidence!=='verified'||f.completionKind!=='gpu-completed'||
    request.sessionID!==f.sessionID||request.generation!==f.generation||request.lifecycleEpoch!==f.lifecycleEpoch||
    !Number.isSafeInteger(request.requestToken)||request.requestToken<=0||
    !Number.isSafeInteger(simulationTick)||simulationTick<=0||
    snapshot?.sessionID!==f.sessionID||snapshot?.capturedFrameID!==f.completedFrames||
    snapshot?.snapshotTick!==simulationTick)return null;
  // Sample identifier is assigned by native, not supplied by the page.
  const {visualSampleID,...frame}=f;
  return {...frame,requestToken:request.requestToken,simulationTick,rgba:[...pixels],checkpoint:snapshot};
}
