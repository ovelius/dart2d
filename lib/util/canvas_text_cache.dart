import 'package:web/web.dart';

const int _maxCachedFonts = 32;
const int _maxEntriesPerFont = 256;

final Map<String, Map<String, double>> _textWidthCache =
    <String, Map<String, double>>{};

/// Returns `context.measureText(text).width` cached by `(context.font, text)`
/// to avoid redundant Canvas2D text layout work on repeated frames.
double measureTextWidth(CanvasRenderingContext2D context, String text) {
  final String font = context.font;
  Map<String, double>? byText = _textWidthCache[font];
  if (byText != null) {
    final double? cached = byText[text];
    if (cached != null) {
      return cached;
    }
  } else {
    if (_textWidthCache.length >= _maxCachedFonts) {
      _textWidthCache.remove(_textWidthCache.keys.first);
    }
    byText = <String, double>{};
    _textWidthCache[font] = byText;
  }
  final double width = context.measureText(text).width.toDouble();
  if (byText.length >= _maxEntriesPerFont) {
    byText.remove(byText.keys.first);
  }
  byText[text] = width;
  return width;
}
