/* Protocol boundary only. Authentication and cryptography must stay in Swift. */
(function(){
  'use strict';
  const PROTOCOL_VERSION=1;
  const peers=new Map();
  const isNum=n=>typeof n==='number'&&Number.isFinite(n)&&Math.abs(n)<200000;
  function receivePeerState(p){
    if(!p||p.protocol!==1||typeof p.peerId!=='string'||p.peerId.length>96||p.peerId.length===0)return false;
    if(!Number.isSafeInteger(p.sequence)||p.sequence<0||!p.position||!['x','y','z'].every(k=>isNum(p.position[k])))return false;
    if(!isNum(p.heading)||!isNum(p.speed)||peers.size>=64&&!peers.has(p.peerId))return false;
    const prev=peers.get(p.peerId);if(prev&&prev.sequence>=p.sequence)return false;
    peers.set(p.peerId,{...p,receivedAt:performance.now()});
    window.dispatchEvent(new CustomEvent('veillink-nyc:peer-state',{detail:peers.get(p.peerId)}));
    return true;
  }
  Object.defineProperty(window,'VeilLinkNYC',{configurable:false,value:Object.freeze({
    protocol:PROTOCOL_VERSION,capabilities:Object.freeze({
      offline:true,sceneLocal:true,transportReady:false,multiplayerReady:false,
      secureTransport:'native-integration-required',remoteAvatarRendering:false
    }),
    receivePeerState,listPeers:()=>[...peers.values()].map(x=>({...x,position:{...x.position}})),
    clearPeers:()=>peers.clear()
  })});
})();