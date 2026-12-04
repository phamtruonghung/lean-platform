/*!
 * tem_scan.js — the camera that reads a production tem's two DataMatrix symbols.
 *
 * The Platform's tem is printed with two DataMatrix symbols — the label's fields
 * (`*mã*lô*số lượng*đơn vị*kho*`) and its identity (`*mô tả*serial*`) — and the
 * same serial is also printed as Code 128 beside them. A scan is a scan of the
 * tem, so the camera asks for both symbologies and hands back every payload it
 * read; `frontend/lib/platform/label_scan.dart` is the only thing that decides
 * which payload is which half of the tem (ADR-0070).
 *
 * Measured on the owner's two photographs, the pure-JS ZXing port in
 * `web/vendor/zxing/` decodes neither symbol at any scale, so the decoder is the
 * vendored zxing-wasm build beside this file (`zxing_reader.js` + `.wasm`,
 * upstream, unmodified). The `GlobalHistogram` binarizer is not a preference:
 * with zxing-cpp's default `LocalAverage` the bag tem (IMG_7392) decodes nothing
 * at 640–2560 px in any rotation, while `GlobalHistogram` reads both of its
 * symbols. A frame is drawn at `min(MAX_WIDTH, video.videoWidth)` px, i.e. 1280
 * from any camera that gives 1280 or more. 1280 is what reads the bag tem's
 * identity half; 1024 does not (owner bag at 1024 px: identity 0 %), and the
 * carton tem alone would do at 1024. Without a size request Chrome hands over
 * 640x480, at which neither owner photo yields the identity half, so `open()`
 * asks for 1920x1080. See `dev/scan-bench/` (RESULTS.md) for the measurements.
 *
 * `window.leanTemScan` is the whole surface the Dart side uses
 * (`lib/platform/tem_camera_web.dart`):
 *
 *     open(hostElement) -> Promise<{ok: true} | {ok: false, code}>
 *     decode()          -> Promise<string[]>   payloads in the current frame
 *     close()           -> void                stops the camera, detaches the video
 *     torchAvailable()  -> boolean             the live video track reports a torch
 *     setTorch(on)      -> Promise<boolean>    the torch state afterwards (false if refused)
 *
 * The torch is a glare aid only: it never touches the frame size or the binarizer.
 * Every failure is reported as a value (`{ok: false, code}`), never as a rejected
 * promise, so the Dart side maps a refusal to its own sentence and no exception
 * crosses the interop boundary.
 */
(function () {
  'use strict';

  var SCRIPT_SRC = 'vendor/zxing-wasm/zxing_reader.js';
  var WASM_SRC = 'vendor/zxing-wasm/zxing_reader.wasm';
  var MAX_WIDTH = 1280;
  // DataMatrix and Code 128 are both asked for on purpose. A tem's two symbols
  // are DataMatrix, but its identity symbol is the small one and a camera frame
  // does not always resolve it; the same serial is printed large as Code 128
  // beside it, and the label reader accepts that printed `S<serial>` as the
  // identity. The label's other linear codes (`Q100`, `7194-3475-3A`) are
  // quantities and lot fragments, and the reader rejects them by shape rather
  // than the camera filtering them out by symbology.
  var OPTIONS = {
    formats: ['DataMatrix', 'Code128'],
    tryHarder: true,
    tryRotate: true,
    binarizer: 'GlobalHistogram',
    maxNumberOfSymbols: 8
  };

  var modulePromise = null;
  var video = null;
  var stream = null;
  var canvas = null;
  var context = null;

  function loadModule() {
    if (modulePromise) return modulePromise;
    modulePromise = new Promise(function (resolve, reject) {
      if (window.ZXingWASM) {
        resolve(window.ZXingWASM);
        return;
      }
      var script = document.createElement('script');
      script.src = SCRIPT_SRC;
      script.async = true;
      script.onload = function () {
        if (window.ZXingWASM) resolve(window.ZXingWASM);
        else reject(new Error('zxing_reader.js loaded but exposed no reader'));
      };
      script.onerror = function () {
        reject(new Error('zxing_reader.js did not load'));
      };
      document.head.appendChild(script);
    }).then(function (module) {
      // The WebAssembly would otherwise be fetched from zxing-wasm's upstream
      // CDN on first use; the plant has no internet path, so it comes from the
      // copy that ships beside this file.
      return module.prepareZXingModule({
        overrides: {
          locateFile: function (path) {
            return /\.wasm$/.test(path) ? WASM_SRC : path;
          }
        },
        fireImmediately: true
      }).then(function () {
        return module;
      });
    });
    modulePromise.catch(function () {
      // A failed load is retried on the next scan rather than cached forever.
      modulePromise = null;
    });
    return modulePromise;
  }

  function open(host) {
    return new Promise(function (resolve) {
      if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
        resolve({ ok: false, code: 'unsupported' });
        return;
      }
      close();
      // Fetch the decoder while the camera is starting: the first frame then
      // does not wait for ~1 MB of reader.
      loadModule().catch(function () {});
      video = document.createElement('video');
      video.setAttribute('playsinline', '');
      video.muted = true;
      video.autoplay = true;
      video.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;object-fit:cover;background:#000;';
      host.textContent = '';
      host.appendChild(video);
      canvas = document.createElement('canvas');
      context = canvas.getContext('2d', { willReadFrequently: true });
      // Every constraint is `ideal`, never `exact`/`min`: a camera that cannot do
      // 1920x1080 must still open, at the nearest size it has.
      navigator.mediaDevices
        .getUserMedia({
          audio: false,
          video: {
            facingMode: { ideal: 'environment' },
            width: { ideal: 1920 },
            height: { ideal: 1080 }
          }
        })
        .then(function (acquired) {
          stream = acquired;
          video.srcObject = acquired;
          var playing = video.play();
          if (playing && playing.catch) playing.catch(function () {});
          resolve({ ok: true });
        })
        .catch(function (error) {
          var name = (error && error.name) || '';
          close();
          resolve({
            ok: false,
            code: name === 'NotAllowedError' || name === 'SecurityError' ? 'permission' : 'failed'
          });
        });
    });
  }

  function decode() {
    if (!video || !context || video.readyState < 2 || !video.videoWidth) {
      return Promise.resolve([]);
    }
    var width = Math.min(MAX_WIDTH, video.videoWidth);
    var height = Math.round((video.videoHeight * width) / video.videoWidth);
    if (canvas.width !== width || canvas.height !== height) {
      canvas.width = width;
      canvas.height = height;
    }
    context.drawImage(video, 0, 0, width, height);
    var frame = context.getImageData(0, 0, width, height);
    return loadModule()
      .then(function (module) {
        return module.readBarcodes(frame, OPTIONS).then(function (results) {
          var payloads = [];
          for (var i = 0; i < results.length; i++) {
            var text = results[i] && results[i].text;
            if (text && payloads.indexOf(text) < 0) payloads.push(text);
          }
          return payloads;
        });
      })
      .catch(function () {
        // A frame the reader cannot parse is the normal case; the next one may.
        return [];
      });
  }

  function liveTrack() {
    if (!stream || !stream.getVideoTracks) return null;
    var tracks = stream.getVideoTracks();
    return tracks.length > 0 ? tracks[0] : null;
  }

  // A torch is offered only where the live track says it has one: Chrome on
  // Android exposes `torch` in the track's capabilities; desktop webcams and
  // iOS Safari do not, and for them there is no button at all.
  function torchAvailable() {
    try {
      var track = liveTrack();
      if (!track || !track.getCapabilities) return false;
      return track.getCapabilities().torch === true;
    } catch (error) {
      return false;
    }
  }

  function setTorch(on) {
    var track = liveTrack();
    if (!track || !torchAvailable()) return Promise.resolve(false);
    return track
      .applyConstraints({ advanced: [{ torch: !!on }] })
      .then(function () {
        return !!on;
      })
      .catch(function () {
        return false;
      });
  }

  function close() {
    try {
      if (stream) stream.getTracks().forEach(function (track) { track.stop(); });
    } catch (error) {
      // A track that is already stopped is not worth reporting.
    }
    stream = null;
    if (video) {
      video.srcObject = null;
      if (video.parentNode) video.parentNode.removeChild(video);
    }
    video = null;
    canvas = null;
    context = null;
  }

  window.leanTemScan = {
    open: open,
    decode: decode,
    close: close,
    torchAvailable: torchAvailable,
    setTorch: setTorch
  };
})();
