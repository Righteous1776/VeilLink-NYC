import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const read = path => fs.readFileSync(path, 'utf8');

test('iOS boots the complete original game HUD instead of the alternate SwiftUI overlay', () => {
  const screen = read('Apps/NYC-iOS/NYCGameScreen.swift');
  const webView = read('Apps/NYC-iOS/NYCWebView.swift');
  const activeScreen = screen.split('private struct NYCNativeHUD')[0];
  assert.match(activeScreen, /NYCWebView\(bridge: bridge\)/);
  assert.doesNotMatch(activeScreen, /NYCNativeHUD\(bridge: bridge\)/);
  assert.match(webView, /__NYC_NATIVE_GAME_UI__ = false;/);
  assert.match(webView, /loadFileURL\(city/);
  assert.match(webView, /__NYC_FORCE_WEBGL2__/);
});

test('original time, teleport, map, telemetry, cameras and touch UI remain in the scene', () => {
  const html = read('Engine/Scene/index.html');
  for (const id of [
    'hud-toolbar', 'time-golden', 'time-midday', 'time-twilight', 'time-midnight',
    'btn-teleport', 'btn-open-map', 'btn-sound', 'btn-toggle-hud',
    'hud-location', 'minimap-card', 'mode-switch', 'hud-cluster',
    'cam-menu-btn', 'camera-popover', 'teleport-popover', 'fullmap-modal',
    'touch-controls', 'touch-stick'
  ]) {
    assert.ok(html.includes('id="' + id + '"'), 'Original game control missing: ' + id);
  }
});

test('mobile styles restore the original radar/gauge and retain touch/safe-area handling', () => {
  const css = read('Runtime/mobile.css');
  assert.match(css, /body\.touch-enabled:not\(\.native-game-ui\) \.radar/);
  assert.match(css, /body\.touch-enabled:not\(\.native-game-ui\) \.gauge/);
  assert.match(css, /body\.touch-enabled:not\(\.native-game-ui\) \.hud-bottom-left/);
  assert.match(css, /body\.touch-enabled:not\(\.native-game-ui\) \.hud-bottom-right/);
  assert.match(css, /@media \(max-height: 540px\) and \(orientation: landscape\)/);
  assert.match(css, /overflow-x: auto/);
  assert.match(css, /env\(safe-area-inset-left\)/);
  assert.match(css, /env\(safe-area-inset-right\)/);
  assert.match(css, /#touch-stick/);
  assert.doesNotMatch(css, /pixelRatio\s*\(\s*0\./);
});
