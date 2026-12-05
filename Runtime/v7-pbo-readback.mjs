// WebGL2 pixel-pack readback for V7. Capture exact on-screen samples before
// presentation, but defer the CPU transfer until the existing GPU fence.
// Never substitute a previous frame or synchronous fallback for failed capture.
import {classifySamples} from './render-evidence.mjs';

export function enqueueFrameReadback(gl,width,height) {
  if(gl.isContextLost())throw Error('PBO context lost before capture');
  if(width!==gl.drawingBufferWidth||height!==gl.drawingBufferHeight||width<2||height<2)
    throw Error('PBO viewport mismatch');
  let buffer=null, previousRead, previousPack, previousDefaultRead;
  let haveRead=false,havePack=false,haveDefault=false,closed=false;
  const requireOK=label=>{
    if(gl.isContextLost())throw Error('PBO context lost at '+label);
    const code=gl.getError();if(code!==gl.NO_ERROR)throw Error('PBO '+label+' GL '+code);
  };
  const close=()=>{if(closed)return;closed=true;if(buffer&&!gl.isContextLost())gl.deleteBuffer(buffer);buffer=null;};
  try {
    requireOK('before capture');
    previousRead=gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);haveRead=true;
    previousPack=gl.getParameter(gl.PIXEL_PACK_BUFFER_BINDING);havePack=true;
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER,null);
    previousDefaultRead=gl.getParameter(gl.READ_BUFFER);haveDefault=true;
    gl.readBuffer(gl.BACK);
    buffer=gl.createBuffer();if(!buffer)throw Error('PBO allocation failed');
    gl.bindBuffer(gl.PIXEL_PACK_BUFFER,buffer);
    gl.bufferData(gl.PIXEL_PACK_BUFFER,64,gl.STREAM_READ);
    requireOK('allocation');
    let i=0;
    for(const y of [.125,.375,.625,.875])for(const x of [.125,.375,.625,.875]){
      gl.readPixels(Math.floor(x*(width-1)),Math.floor(y*(height-1)),1,1,gl.RGBA,gl.UNSIGNED_BYTE,i);
      i+=4;
    }
    requireOK('enqueue');
  }catch(error){close();throw error;}
  finally{
    try{
      if(haveDefault)gl.readBuffer(previousDefaultRead);
      if(haveRead)gl.bindFramebuffer(gl.READ_FRAMEBUFFER,previousRead);
      if(havePack)gl.bindBuffer(gl.PIXEL_PACK_BUFFER,previousPack);
    }catch(error){close();throw error;}
  }
  return {
    // Caller owns the exclusive frame lease and must await a real fence.
    collect(){
      if(closed)throw Error('PBO already closed');
      if(gl.isContextLost())throw Error('PBO context lost before transfer');
      const old=gl.getParameter(gl.PIXEL_PACK_BUFFER_BINDING);
      try{
        const pixels=new Uint8Array(64);
        gl.bindBuffer(gl.PIXEL_PACK_BUFFER,buffer);
        gl.getBufferSubData(gl.PIXEL_PACK_BUFFER,0,pixels);
        requireOK('transfer');
        return {...classifySamples(pixels),rgba:Array.from(pixels)};
      }finally{
        try{gl.bindBuffer(gl.PIXEL_PACK_BUFFER,old);}finally{close();}
      }
    },
    close
  };
}
