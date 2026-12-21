# Debugging Production Crashes (GA4 + Source Maps)

## How Exception Reporting Works

Uncaught JS errors (`window.onerror`, `unhandledrejection` in `web/index.html`) and Dart errors (`GaReporter.reportError` in `lib/bindings/annotations.dart`) are sent to Google Analytics 4 as `exception` events with a 100-character `description` parameter.

To keep stack coordinates intact within GA4's 100-character limit, the formatter extracts up to 3 `line:col` frames and reserves space at the end, truncating only the error message prefix:

```text
TypeError: Cannot read properties of null @ 1:482910<1:51203<1:9912
```

---

## GA4 Custom Dimension Setup

GA4 does not display `description` on `exception` events in standard reports unless it is registered as a Custom Dimension:

1. Open **Google Analytics** → **Admin** (gear icon, bottom-left).
2. Under **Data display**, select **Custom definitions**.
3. Click **Create custom dimension**:
   - **Dimension name:** `Exception Description`
   - **Scope:** `Event`
   - **Event parameter:** `description`
4. Save. *(New dimensions take ~24–48 hours to appear in standard reports; live values appear sooner in **Reports → Realtime** or **Explore → Free form** filtered to `Event name = exception`.)*

---

## Decoding Minified Stack Traces

### 1. Generate a Source Map for the Release Build

`webdev build` in release mode does not emit `.js.map` files into `build/`. Compile with `dart compile js` to produce `build/wormworld.dart.js.map` (keep the `.js.map` file locally or remove it from the deployed directory if you do not want public source maps):

```powershell
dart compile js -O2 --minify -o build/wormworld.dart.js web/wormworld.dart
```

### 2. Decode a GA4 `description` String

Pass the full GA4 `description` string (or individual `line:col` pairs) to `tool/decode_crash.dart`:

```powershell
dart run tool/decode_crash.dart "TypeError: Cannot read 'x' @ 1:482910<1:51203<1:9912"
```

Optional `--map <path>` overrides the default `build/wormworld.dart.js.map` path:

```powershell
dart run tool/decode_crash.dart --map path/to/wormworld.dart.js.map 1:482910
```
