import 'dart:math' as math;
import 'dart:typed_data';

/// A single H.264 access unit emitted by WebCodecs [VideoEncoder].
class EncodedClipChunk {
  final Uint8List data;
  final bool isKey;
  final int timestampUs;
  final int durationUs;

  const EncodedClipChunk({
    required this.data,
    required this.isKey,
    required this.timestampUs,
    required this.durationUs,
  });
}

/// Frozen highest-scoring death clip ready to be muxed into an MP4.
class BestDeathClip {
  final Uint8List avcC;
  final List<EncodedClipChunk> chunks;
  final int score;
  final String label;

  const BestDeathClip({
    required this.avcC,
    required this.chunks,
    required this.score,
    required this.label,
  });
}

/// Rolling ~5-second H.264 chunk buffer and best-clip selector.
class DeathClipBuffer {
  /// ~6.0s window so 4.5s pre-death + 1.5s post-death fits cleanly.
  static const int BUFFER_WINDOW_US = 6000000;

  Uint8List? _avcC;
  final List<EncodedClipChunk> _chunks = <EncodedClipChunk>[];
  BestDeathClip? _bestClip;

  BestDeathClip? get bestClip => _bestClip;
  int get bufferedChunkCount => _chunks.length;
  bool hasBestClip() => _bestClip != null && _bestClip!.chunks.isNotEmpty;

  void onEncodedChunk(
    Uint8List? avcC,
    Uint8List data,
    bool isKey,
    int timestampUs,
    int durationUs,
  ) {
    if (avcC != null && avcC.isNotEmpty) {
      _avcC = Uint8List.fromList(avcC);
    }
    _chunks.add(EncodedClipChunk(
      data: data,
      isKey: isKey,
      timestampUs: timestampUs,
      durationUs: durationUs,
    ));
    _trimBuffer();
  }

  void _trimBuffer() {
    if (_chunks.length <= 2) return;
    final int latestUs = _chunks.last.timestampUs;
    final int cutoffUs = latestUs - BUFFER_WINDOW_US;
    // Keep from the last keyframe at or before cutoffUs so playback always starts on a keyframe.
    int keepFrom = 0;
    for (int i = 0; i < _chunks.length; i++) {
      if (_chunks[i].isKey && _chunks[i].timestampUs <= cutoffUs) {
        keepFrom = i;
      }
    }
    if (keepFrom > 0) {
      _chunks.removeRange(0, keepFrom);
    }
  }

  bool snapshotBestClip(int score, String label) {
    if (_avcC == null || _chunks.isEmpty) return false;
    if (_bestClip != null && score <= _bestClip!.score) return false;

    int firstKey = -1;
    for (int i = 0; i < _chunks.length; i++) {
      if (_chunks[i].isKey) {
        firstKey = i;
        break;
      }
    }
    if (firstKey < 0) return false;

    _bestClip = BestDeathClip(
      avcC: Uint8List.fromList(_avcC!),
      chunks: _chunks.sublist(firstKey),
      score: score,
      label: label.isEmpty ? 'Death score $score' : label,
    );
    return true;
  }

  Uint8List? buildBestClipMp4({required int width, required int height}) {
    final BestDeathClip? clip = _bestClip;
    if (clip == null || clip.chunks.isEmpty) return null;
    return Mp4Muxer.mux(
      avcC: clip.avcC,
      chunks: clip.chunks,
      width: width,
      height: height,
    );
  }

  void reset() {
    _avcC = null;
    _chunks.clear();
    _bestClip = null;
  }
}

/// Minimal ISO BMFF (MP4) muxer for H.264 (`avc1`) video chunks.
class Mp4Muxer {
  static const int _timescale = 90000;

  static Uint8List mux({
    required Uint8List avcC,
    required List<EncodedClipChunk> chunks,
    required int width,
    required int height,
  }) {
    final Uint8List ftyp = _box('ftyp', [
      ..._ascii('isom'),
      ..._u32(512),
      ..._ascii('isom'),
      ..._ascii('iso2'),
      ..._ascii('avc1'),
      ..._ascii('mp41'),
    ]);

    int mdatSize = 8;
    final List<int> durations = <int>[];
    int totalDuration = 0;
    final List<int> keyIndices = <int>[];
    for (int i = 0; i < chunks.length; i++) {
      final EncodedClipChunk c = chunks[i];
      mdatSize += c.data.length;
      final int d =
          math.max(1, ((c.durationUs * _timescale) / 1000000).round());
      durations.add(d);
      totalDuration += d;
      if (c.isKey) {
        keyIndices.add(i + 1);
      }
    }

    final Uint8List mvhd = _fullBox('mvhd', 0, 0, [
      ..._u32(0),
      ..._u32(0),
      ..._u32(_timescale),
      ..._u32(totalDuration),
      ..._u32(0x00010000),
      ..._u16(0x0100),
      ...Uint8List(10),
      ..._u32(0x00010000),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0x00010000),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0x40000000),
      ...Uint8List(24),
      ..._u32(2),
    ]);

    final Uint8List tkhd = _fullBox('tkhd', 0, 3, [
      ..._u32(0),
      ..._u32(0),
      ..._u32(1),
      ..._u32(0),
      ..._u32(totalDuration),
      ...Uint8List(8),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u16(0),
      ..._u32(0x00010000),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0x00010000),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0),
      ..._u32(0x40000000),
      ..._u32(width << 16),
      ..._u32(height << 16),
    ]);

    final Uint8List mdhd = _fullBox('mdhd', 0, 0, [
      ..._u32(0),
      ..._u32(0),
      ..._u32(_timescale),
      ..._u32(totalDuration),
      ..._u16(0x55c4),
      ..._u16(0),
    ]);

    final Uint8List hdlr = _fullBox('hdlr', 0, 0, [
      ..._u32(0),
      ..._ascii('vide'),
      ...Uint8List(12),
      ..._ascii('VideoHandler'),
      0,
    ]);

    final Uint8List vmhd = _fullBox('vmhd', 0, 1, Uint8List(8));
    final Uint8List url = _fullBox('url ', 0, 1, const <int>[]);
    final Uint8List dref = _fullBox('dref', 0, 0, [..._u32(1), ...url]);
    final Uint8List dinf = _box('dinf', dref);

    final Uint8List avcCBox = _box('avcC', avcC);
    final Uint8List avc1 = _box('avc1', [
      ...Uint8List(6),
      ..._u16(1),
      ...Uint8List(16),
      ..._u16(width),
      ..._u16(height),
      ..._u32(0x00480000),
      ..._u32(0x00480000),
      ..._u32(0),
      ..._u16(1),
      ...Uint8List(32),
      ..._u16(0x0018),
      ..._u16(0xffff),
      ...avcCBox,
    ]);
    final Uint8List stsd = _fullBox('stsd', 0, 0, [..._u32(1), ...avc1]);

    // Run-length encode sample durations into stts.
    final List<({int count, int dur})> sttsEntries =
        <({int count, int dur})>[];
    for (final int d in durations) {
      if (sttsEntries.isNotEmpty && sttsEntries.last.dur == d) {
        final ({int count, int dur}) prev = sttsEntries.last;
        sttsEntries[sttsEntries.length - 1] =
            (count: prev.count + 1, dur: prev.dur);
      } else {
        sttsEntries.add((count: 1, dur: d));
      }
    }
    final BytesBuilder sttsBody = BytesBuilder(copy: false)
      ..add(_u32(sttsEntries.length));
    for (final ({int count, int dur}) e in sttsEntries) {
      sttsBody
        ..add(_u32(e.count))
        ..add(_u32(e.dur));
    }
    final Uint8List stts = _fullBox('stts', 0, 0, sttsBody.takeBytes());

    final Uint8List stsc = _fullBox(
        'stsc', 0, 0, [..._u32(1), ..._u32(1), ..._u32(chunks.length), ..._u32(1)]);

    final BytesBuilder stszBody = BytesBuilder(copy: false)
      ..add(_u32(0))
      ..add(_u32(chunks.length));
    for (final EncodedClipChunk c in chunks) {
      stszBody.add(_u32(c.data.length));
    }
    final Uint8List stsz = _fullBox('stsz', 0, 0, stszBody.takeBytes());

    final BytesBuilder stssBody = BytesBuilder(copy: false)
      ..add(_u32(keyIndices.length));
    for (final int idx in keyIndices) {
      stssBody.add(_u32(idx));
    }
    final Uint8List stss = _fullBox('stss', 0, 0, stssBody.takeBytes());

    Uint8List buildMoov(int chunkOffset) {
      final Uint8List stco =
          _fullBox('stco', 0, 0, [..._u32(1), ..._u32(chunkOffset)]);
      final Uint8List stbl = _box('stbl', [
        ...stsd,
        ...stts,
        ...stss,
        ...stsc,
        ...stsz,
        ...stco,
      ]);
      final Uint8List minf = _box('minf', [...vmhd, ...dinf, ...stbl]);
      final Uint8List mdia = _box('mdia', [...mdhd, ...hdlr, ...minf]);
      final Uint8List trak = _box('trak', [...tkhd, ...mdia]);
      return _box('moov', [...mvhd, ...trak]);
    }

    final int moovSize = buildMoov(0).length;
    final int firstChunkOffset = ftyp.length + moovSize + 8;
    final Uint8List moov = buildMoov(firstChunkOffset);

    final Uint8List out = Uint8List(ftyp.length + moov.length + mdatSize);
    int pos = 0;
    out.setRange(pos, pos + ftyp.length, ftyp);
    pos += ftyp.length;
    out.setRange(pos, pos + moov.length, moov);
    pos += moov.length;
    out.setRange(pos, pos + 4, _u32(mdatSize));
    pos += 4;
    out.setRange(pos, pos + 4, _ascii('mdat'));
    pos += 4;
    for (final EncodedClipChunk c in chunks) {
      out.setRange(pos, pos + c.data.length, c.data);
      pos += c.data.length;
    }
    return out;
  }

  static List<int> _u32(int v) => <int>[
        (v >>> 24) & 0xff,
        (v >>> 16) & 0xff,
        (v >>> 8) & 0xff,
        v & 0xff,
      ];

  static List<int> _u16(int v) => <int>[
        (v >>> 8) & 0xff,
        v & 0xff,
      ];

  static List<int> _ascii(String s) => s.codeUnits.map((int c) => c & 0xff).toList();

  static Uint8List _box(String type, List<int> body) {
    final int total = 8 + body.length;
    final Uint8List out = Uint8List(total);
    out.setRange(0, 4, _u32(total));
    out.setRange(4, 8, _ascii(type));
    out.setRange(8, total, body);
    return out;
  }

  static Uint8List _fullBox(
      String type, int version, int flags, List<int> body) {
    return _box(type, <int>[
      version & 0xff,
      (flags >>> 16) & 0xff,
      (flags >>> 8) & 0xff,
      flags & 0xff,
      ...body,
    ]);
  }
}
