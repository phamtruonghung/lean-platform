# Vendor: zxing-wasm 3.1.6 (IIFE reader build)

`zxing_reader.js` and `zxing_reader.wasm` are the zxing-wasm 3.1.6 reader build
(MIT, https://github.com/Sec-ant/zxing-wasm), which wraps ZXing-C++
(Apache-2.0, https://github.com/zxing-cpp/zxing-cpp) compiled to WebAssembly.
The header of `zxing_reader.js` records the `.wasm` hash this build expects.
`tem_scan.js` is this repository's own code, not vendored.

## Licences

- `LICENSE` — zxing-wasm's own MIT licence, from tag `v3.1.6`, unmodified.
- `LICENSE.zxing-cpp` — ZXing-C++'s Apache-2.0 licence, unmodified, taken at
  the revision zxing-wasm v3.1.6 pins as its `zxing-cpp` git submodule:
  `2c3dcfeffa7878950a58c1703c86774a428b0c91`
  (https://github.com/zxing-cpp/zxing-cpp/tree/2c3dcfeffa7878950a58c1703c86774a428b0c91).

## Why a copy lives in the repository

See `../zxing/README.md`: a label read must not leave the plant's network, and
the decoder is loaded lazily from our own origin on the first scan.
