/**
 * Narrow local game-control protocol for the independent iOS SwiftUI shell.
 * This module has NO access to VeilLink encrypted transport or peer identities.
 * Commands operate only on already-local scene controllers; no network access.
 */
const CONTROLS = new Set(['forward','backward','up','down','boost']);
const MODES = new Set(['person','car','cyclist','helicopter']);
const TIMES = new Set(['golden','midday','twilight','midnight']);

export function installNativeGameHost(api, host = globalThis) {
  if (!host.__NYC_NATIVE_GAME_UI__) return null;
  const win = host.window || host;
  const doc = host.document || win.document;
  doc?.body?.classList?.add('native-game-ui', 'touch-enabled');

  const post = (type, fields = {}) => {
    const handler = win.webkit?.messageHandlers?.veillinkGame;
    if (!handler || typeof handler.postMessage !== 'function') return;
    handler.postMessage({ protocol: 1, type, ...fields });
  };
  // Car physics checks forward first. When both pedals are held, give the
  // brake priority and restore throttle only after brake release.
  const heldDrive = { forward: 0, backward: 0 };
  const applyDrive = () => {
    api.controller.setTouchInput('forward', heldDrive.backward > 0 ? 0 : heldDrive.forward);
    api.controller.setTouchInput('backward', heldDrive.backward);
  };
  const clear = () => {
    heldDrive.forward = 0;
    heldDrive.backward = 0;
    api.controller.clearTouchInput();
  };
  // Prevent retained accelerator/steer when WKWebView is backgrounded or
  // its document is navigated away. This is a second safety layer after
  // UIKit's willResignActive release message.
  doc?.addEventListener?.('visibilitychange', () => { if (doc.hidden) clear(); });
  win?.addEventListener?.('pagehide', clear);
  const command = request => {
    if (!request || request.protocol !== 1 || typeof request.kind !== 'string') return false;
    const kind = request.kind;
    if (kind === 'release') {
      clear();
      return true;
    }
    if (kind === 'control') {
      if (api.isMapOpen() || doc?.hidden) return false;
      if (!CONTROLS.has(request.action) || !Number.isFinite(request.value)) return false;
      const value = Math.max(0, Math.min(1, request.value));
      if (request.action === 'forward' || request.action === 'backward') {
        heldDrive[request.action] = value;
        applyDrive();
      } else {
        api.controller.setTouchInput(request.action, value);
      }
      return true;
    }
    if (kind === 'steer') {
      if (api.isMapOpen() || doc?.hidden || !Number.isFinite(request.value)) return false;
      const steer = Math.max(-1, Math.min(1, request.value));
      api.controller.setTouchInput('left', Math.max(0, -steer));
      api.controller.setTouchInput('right', Math.max(0, steer));
      return true;
    }
    if (kind === 'mode') {
      if (!MODES.has(request.mode)) return false;
      clear();
      api.onMode(request.mode);
      return true;
    }
    if (kind === 'map') {
      if (typeof request.open !== 'boolean') return false;
      clear();
      api.onMap(request.open);
      return true;
    }
    if (kind === 'camera') { api.onCameraCycle(); return true; }
    if (kind === 'reset-camera') { api.onCameraReset(); return true; }
    if (kind === 'horn') { if (api.controller.activeMode !== 'car') return false; api.onHorn(); return true; }
    if (kind === 'time') {
      if (!TIMES.has(request.preset)) return false;
      api.onTime(request.preset);
      return true;
    }
    return false;
  };
  Object.defineProperty(win, 'VeilLinkNYCGame', {
    value: Object.freeze({ protocol: 1, command }),
    configurable: false,
    writable: false
  });
  return Object.freeze({
    ready: mode => post('nyc.ready', { mode }),
    modeChanged: mode => post('nyc.mode', { mode }),
    mapChanged: open => post('nyc.map', { open: Boolean(open) })
  });
}
