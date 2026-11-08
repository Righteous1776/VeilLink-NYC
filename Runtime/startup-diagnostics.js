/*
 * App-start diagnostics: included at build time before the Three.js entry.
 * No credentials, remote URLs or analytics. Messages go only to the native
 * WKScriptMessageHandler and are short, bounded and safe for a test screenshot.
 */
(function () {
  'use strict';
  var lastStage = 'html-bootstrap';
  var emit = function(type, stage, detail) {
    var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.veillinkGame;
    if (!handler || typeof handler.postMessage !== 'function') return;
    var info = typeof detail === 'string' ? detail.slice(0, 480) : '';
    try { handler.postMessage({protocol:1, type:type, stage:stage, detail:info}); } catch (_) {}
  };
  var stages = {
    'html-bootstrap':'载入离线网页',
    'dom-ready':'离线网页已解析',
    'engine-entered':'城市引擎已启动',
    'graphics-backend-probe':'检查设备图形支持',
    'renderer-initializing':'启动 3D 渲染器',
    'renderer-ready-webgl2':'WebGL 2 已初始化',
    'renderer-ready-webgpu':'WebGPU 已初始化',
    'city-geometry-building':'构建纽约城市',
    'shaders-compiling':'编译城市着色器',
    'first-frame-wait':'等待城市首帧',
    'scene-ready':'城市已显示'
  };
  var stage = function(next) {
    if (!Object.prototype.hasOwnProperty.call(stages, next)) return;
    lastStage = next;
    emit('nyc.stage', next, stages[next]);
  };
  var failure = function(reason) {
    var detail = 'Unknown scene initialization failure';
    if (reason) {
      detail = String(reason.stack || reason.message || reason);
    }
    emit('nyc.failure', lastStage, detail);
  };
  Object.defineProperty(window, '__NYC_BOOT_REPORT__', {
    configurable:false, value:Object.freeze({stage:stage, failure:failure})
  });
  window.addEventListener('error', function(event) {
    // Syntax errors in the large offline bundle are captured as well.
    var source = event && event.filename ? String(event.filename).split('/').pop() : '';
    failure((event && event.message ? String(event.message) : 'JavaScript error') +
      (source ? ' in '+source : '') +
      (event && event.lineno ? ':'+event.lineno : ''));
  });
  window.addEventListener('unhandledrejection', function(event) {
    failure(event && event.reason ? event.reason : 'Unhandled JavaScript rejection');
  });
  document.addEventListener('DOMContentLoaded', function() { stage('dom-ready'); });
  stage('html-bootstrap');
})();