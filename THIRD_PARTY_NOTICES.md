# Third-party notices

Third-party assets that are copied into this repository (vendored) or bundled
with the app, with their licences. Each licence file is the upstream text,
unmodified.

| Path | Component and version | Licence | Upstream source | Licence file |
| --- | --- | --- | --- | --- |
| `frontend/web/vendor/zxing/` | @zxing/library 0.23.0 (UMD build) | Apache-2.0 | https://github.com/zxing-js/library | `frontend/web/vendor/zxing/LICENSE` |
| `frontend/web/vendor/zxing-wasm/` (`zxing_reader.js`, `zxing_reader.wasm`) | zxing-wasm 3.1.6 (reader build) | MIT | https://github.com/Sec-ant/zxing-wasm | `frontend/web/vendor/zxing-wasm/LICENSE` |
| `frontend/web/vendor/zxing-wasm/` (compiled into `zxing_reader.wasm`) | ZXing-C++ (revision `2c3dcfeffa7878950a58c1703c86774a428b0c91`, the submodule pinned by zxing-wasm v3.1.6) | Apache-2.0 | https://github.com/zxing-cpp/zxing-cpp | `frontend/web/vendor/zxing-wasm/LICENSE.zxing-cpp` |
| `frontend/assets/fonts/` (`Roboto-Regular.ttf`, `Roboto-Medium.ttf`, `Roboto-Bold.ttf`) | Roboto, copyright the Roboto Project Authors | Apache-2.0 | https://github.com/googlefonts/roboto | `frontend/assets/fonts/LICENSE` |

`frontend/web/vendor/zxing/LICENSE` also carries the notice of code that
@zxing/library itself incorporates.

Dependencies resolved by package managers are not vendored here. Packages from
pub (`frontend/pubspec.lock`) and npm (`backend/package-lock.json`) are governed
by their own licences, as resolved by those lockfiles.
