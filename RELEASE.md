# Production Build Guide

Yes — everything you deploy lives in `build/`. Making a production build is a 3-step process:

## 1. Bump Version & Cache-Bust

1. **Protocol version (if gameplay/network protocol changed):**
   Increment `PROTOCOL_VERSION` in `lib/util/gamestate.dart`.
2. **Cache-bust `index.html`:**
   Update the `?v=...` query parameter on the script tag in `web/index.html` (`wormworld.dart.js?v=...`) to match `PROTOCOL_VERSION` (or increment it if `PROTOCOL_VERSION` was unchanged) so browsers fetch the new JS bundle instead of a cached copy.

## 2. Build `build/` Assets

Run `webdev build` to populate `build/` with `index.html`, `manifest.json`, `.htaccess`, `img/`, `snd/`, and the compiled bundle:

```powershell
webdev build
```

*(If `webdev serve` is currently running, stop it first if the build daemon reports a lock conflict.)*

## 3. Generate Minified JS + Source Map

`webdev build` in release mode does not emit `.js.map` files into `build/`. Run `dart compile js` afterwards to overwrite `build/wormworld.dart.js` with the minified bundle **and** generate `build/wormworld.dart.js.map`:

```powershell
dart compile js -O3 --minify -o build/wormworld.dart.js web/wormworld.dart
mkdir -Force maps | Out-Null
Copy-Item build/wormworld.dart.js.map maps/wormworld-v<VERSION>.dart.js.map
```

Replacing `<VERSION>` with the `PROTOCOL_VERSION` (or `?v=...` value). `maps/*.js.map` is gitignored so versioned maps stay locally for decoding older GA4 crashes with `tool/decode_crash.dart`.

## Deploying `build/`

- Upload the contents of `build/` to your web host.
- **About `build/wormworld.dart.js.map`:**
  - Leaving it in `build/` is fine for an open-source project (and lets browser DevTools show Dart stack traces automatically).
  - If you prefer not to serve source maps publicly, delete `build/wormworld.dart.js.map` after copying it to `maps/`.
  - `tool/decode_crash.dart` automatically loads `maps/wormworld-v<PROTOCOL_VERSION>.dart.js.map` (falling back to `build/wormworld.dart.js.map`), or pass `--version <N>` / `--map <path>` to decode an older release.

See [DEBUG_CRASHES.md](DEBUG_CRASHES.md) for GA4 Custom Dimension setup and decoding crash reports.
