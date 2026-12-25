import 'dart:convert';
import 'dart:io';

/// Decodes minified `line:col` coordinates (or a full GA4 `exception`
/// description like `"TypeError: ... @ 1:482910<1:51203"`) using a V3 `.js.map`.
///
/// When `--map` is omitted, defaults to `maps/wormworld-v<PROTOCOL_VERSION>.dart.js.map`
/// (from `lib/util/gamestate.dart`), falling back to `build/wormworld.dart.js.map`.
///
/// Usage:
///   dart run tool/decode_crash.dart "TypeError: ... @ 1:482910<1:51203"
///   dart run tool/decode_crash.dart --version 30 851:63 43533:10
///   dart run tool/decode_crash.dart --map path/to/wormworld.dart.js.map 1:482910
void main(List<String> args) {
  String? explicitMapPath;
  String? explicitVersion;
  final List<String> inputs = <String>[];

  for (int i = 0; i < args.length; i++) {
    if (args[i] == '--map' && i + 1 < args.length) {
      explicitMapPath = args[++i];
    } else if (args[i] == '--version' && i + 1 < args.length) {
      explicitVersion = args[++i];
    } else if (args[i] == '-h' || args[i] == '--help') {
      _printUsage();
      return;
    } else {
      inputs.add(args[i]);
    }
  }

  if (inputs.isEmpty) {
    _printUsage();
    exitCode = 64;
    return;
  }

  final String mapPath = _resolveMapPath(explicitMapPath, explicitVersion);
  final File mapFile = File(mapPath);
  if (!mapFile.existsSync()) {
    stderr.writeln('Source map not found: $mapPath');
    stderr.writeln(
        'Generate one with: dart compile js -O3 --minify -o build/wormworld.dart.js web/wormworld.dart');
    stderr.writeln(
        'And archive it to: maps/wormworld-v<VERSION>.dart.js.map');
    exitCode = 1;
    return;
  }

  stdout.writeln('Using source map: $mapPath');
  final Map<String, dynamic> jsonMap =
      jsonDecode(mapFile.readAsStringSync()) as Map<String, dynamic>;
  final _SourceMapV3 sourceMap = _SourceMapV3.parse(jsonMap);

  final RegExp coordPattern = RegExp(r'(\d+):(\d+)');
  final List<({int line, int col})> coords = <({int line, int col})>[];
  for (final String input in inputs) {
    for (final Match m in coordPattern.allMatches(input)) {
      coords.add((
        line: int.parse(m.group(1)!),
        col: int.parse(m.group(2)!),
      ));
    }
  }

  if (coords.isEmpty) {
    stderr.writeln('No line:col coordinates found in: ${inputs.join(' ')}');
    exitCode = 64;
    return;
  }

  for (final ({int line, int col}) c in coords) {
    final _MappingEntry? entry = sourceMap.lookup(c.line, c.col);
    if (entry == null) {
      print('${c.line}:${c.col} -> <unmapped>');
    } else {
      final String sym = entry.name != null ? ' (${entry.name})' : '';
      print(
          '${c.line}:${c.col} -> ${entry.source}:${entry.sourceLine}:${entry.sourceColumn}$sym');
    }
  }
}

String _resolveMapPath(String? explicitMapPath, String? explicitVersion) {
  if (explicitMapPath != null) {
    return explicitMapPath;
  }
  if (explicitVersion != null) {
    return 'maps/wormworld-v$explicitVersion.dart.js.map';
  }
  final String? latestVersion = _readProtocolVersion();
  if (latestVersion != null) {
    final String versioned = 'maps/wormworld-v$latestVersion.dart.js.map';
    if (File(versioned).existsSync()) {
      return versioned;
    }
  }
  return 'build/wormworld.dart.js.map';
}

String? _readProtocolVersion() {
  final File file = File('lib/util/gamestate.dart');
  if (!file.existsSync()) {
    return null;
  }
  final Match? match = RegExp(r'static\s+const\s+int\s+PROTOCOL_VERSION\s*=\s*(\d+)\s*;')
      .firstMatch(file.readAsStringSync());
  return match?.group(1);
}

void _printUsage() {
  stdout.writeln(
      'Usage: dart run tool/decode_crash.dart [--version <N> | --map <path.js.map>] <error-or-line:col...>');
}

class _MappingEntry {
  final int genColumn;
  final String source;
  final int sourceLine; // 1-based
  final int sourceColumn; // 1-based
  final String? name;

  const _MappingEntry({
    required this.genColumn,
    required this.source,
    required this.sourceLine,
    required this.sourceColumn,
    this.name,
  });
}

class _SourceMapV3 {
  final List<List<_MappingEntry>> _lines;

  _SourceMapV3(this._lines);

  static _SourceMapV3 parse(Map<String, dynamic> json) {
    final List<String> sources =
        (json['sources'] as List<dynamic>).cast<String>();
    final List<String> names =
        ((json['names'] as List<dynamic>?) ?? const <dynamic>[]).cast<String>();
    final String mappings = json['mappings'] as String;

    final List<List<_MappingEntry>> lines = <List<_MappingEntry>>[];
    int srcIndex = 0;
    int srcLine = 0;
    int srcCol = 0;
    int nameIndex = 0;

    for (final String lineStr in mappings.split(';')) {
      final List<_MappingEntry> entries = <_MappingEntry>[];
      int genCol = 0;
      if (lineStr.isNotEmpty) {
        for (final String seg in lineStr.split(',')) {
          if (seg.isEmpty) {
            continue;
          }
          final List<int> vals = _decodeVlq(seg);
          genCol += vals[0];
          if (vals.length >= 4) {
            srcIndex += vals[1];
            srcLine += vals[2];
            srcCol += vals[3];
            String? name;
            if (vals.length >= 5) {
              nameIndex += vals[4];
              if (nameIndex >= 0 && nameIndex < names.length) {
                name = names[nameIndex];
              }
            }
            if (srcIndex >= 0 && srcIndex < sources.length) {
              entries.add(_MappingEntry(
                genColumn: genCol,
                source: sources[srcIndex],
                sourceLine: srcLine + 1,
                sourceColumn: srcCol + 1,
                name: name,
              ));
            }
          }
        }
      }
      lines.add(entries);
    }
    return _SourceMapV3(lines);
  }

  /// Looks up a 1-based [line] and 1-based [column] in generated JS.
  _MappingEntry? lookup(int line, int column) {
    final int lineIdx = line - 1;
    final int targetCol = (column - 1).clamp(0, 1 << 30);
    if (lineIdx < 0 || lineIdx >= _lines.length) {
      return null;
    }
    final List<_MappingEntry> entries = _lines[lineIdx];
    if (entries.isEmpty) {
      return null;
    }
    int lo = 0;
    int hi = entries.length - 1;
    _MappingEntry? best;
    while (lo <= hi) {
      final int mid = (lo + hi) >> 1;
      if (entries[mid].genColumn <= targetCol) {
        best = entries[mid];
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return best;
  }

  static const String _b64 =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

  static List<int> _decodeVlq(String segment) {
    final List<int> result = <int>[];
    int value = 0;
    int shift = 0;
    for (int i = 0; i < segment.length; i++) {
      final int digit = _b64.indexOf(segment[i]);
      if (digit < 0) {
        throw FormatException('Invalid VLQ digit: ${segment[i]}');
      }
      final bool continuation = (digit & 32) != 0;
      value += (digit & 31) << shift;
      if (continuation) {
        shift += 5;
      } else {
        final bool negate = (value & 1) != 0;
        final int signed = value >> 1;
        result.add(negate ? -signed : signed);
        value = 0;
        shift = 0;
      }
    }
    return result;
  }
}
