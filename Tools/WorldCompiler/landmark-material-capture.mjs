// Native-only capture hook for immutable original boroughs.js.
// Original TSL swatches are sRGB values. Material.color is white when
// colorNode supplies the actual color, so preserve the author's swatch
// directly, not a reverse conversion of the approximate linear uniform.
export function injectLandmarkSwatches(source){
  const replace=(from,to)=>{
    if(source.split(from).length!==2)throw Error('landmark material capture anchor changed: '+from);
    source=source.replace(from,to);
  };
  replace('  const base = srgbUniform(rgb[0], rgb[1], rgb[2]);',
          '  mat.userData.nativeBaseSRGB = rgb.slice();\\n  const base = srgbUniform(rgb[0], rgb[1], rgb[2]);'.replace('\\n','\n'));
  replace('  const c = srgbUniform(rgb[0], rgb[1], rgb[2]);',
          '  mat.userData.nativeBaseSRGB = rgb.slice();\\n  const c = srgbUniform(rgb[0], rgb[1], rgb[2]);'.replace('\\n','\n'));
  replace('  glassBand.colorNode = srgb(0.3, 0.45, 0.6);',
          '  glassBand.userData.nativeBaseSRGB = [0.3, 0.45, 0.6];\\n  glassBand.colorNode = srgb(0.3, 0.45, 0.6);'.replace('\\n','\n'));
  return source;
}
export function capturedLandmarkRGB(material){
  const swatch=material?.userData?.nativeBaseSRGB;
  if(swatch!==undefined){
    if(!Array.isArray(swatch)||swatch.length!==3||swatch.some(v=>!Number.isFinite(v)||v<0||v>1))throw Error('invalid original landmark swatch');
    return swatch.reduce((rgb,c)=>(rgb<<8)|Math.round(c*255),0);
  }
  return material?.color?.getHex()??0xb0b6bb;
}
