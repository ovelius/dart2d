import 'dart:typed_data';

import 'package:dart2d/util/mp4_muxer.dart';
import 'package:test/test.dart';

int _readU32(Uint8List bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];

int _readU16(Uint8List bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

String _readFourCC(Uint8List bytes, int offset) =>
    String.fromCharCodes(bytes.sublist(offset, offset + 4));

int _findBoxOffset(Uint8List bytes, String fourCC, {int start = 0, int? end}) {
  final int limit = end ?? bytes.length;
  int pos = start;
  while (pos + 8 <= limit) {
    final int size = _readU32(bytes, pos);
    final String type = _readFourCC(bytes, pos + 4);
    if (type == fourCC) return pos;
    if (size <= 0) break;
    pos += size;
  }
  return -1;
}

void main() {
  group('Mp4Muxer', () {
    test('muxes valid ftyp, moov, and mdat with exact stco chunk offset', () {
      final Uint8List avcC = Uint8List.fromList(<int>[1, 0x42, 0x00, 0x1e, 0xff]);
      final Uint8List keyPayload = Uint8List.fromList(<int>[0, 0, 0, 2, 0x65, 1]);
      final Uint8List deltaPayload = Uint8List.fromList(<int>[0, 0, 0, 2, 0x41, 2]);
      final Uint8List mp4 = Mp4Muxer.mux(
        avcC: avcC,
        chunks: <EncodedClipChunk>[
          EncodedClipChunk(
            data: keyPayload,
            isKey: true,
            timestampUs: 0,
            durationUs: 41667,
          ),
          EncodedClipChunk(
            data: deltaPayload,
            isKey: false,
            timestampUs: 41667,
            durationUs: 41667,
          ),
          EncodedClipChunk(
            data: keyPayload,
            isKey: true,
            timestampUs: 83334,
            durationUs: 50000,
          ),
        ],
        width: 848,
        height: 480,
      );

      // Top-level boxes: ftyp -> moov -> mdat
      expect(_readFourCC(mp4, 4), equals('ftyp'));
      final int ftypSize = _readU32(mp4, 0);
      expect(_readFourCC(mp4, ftypSize + 4), equals('moov'));
      final int moovSize = _readU32(mp4, ftypSize);
      final int mdatOffset = ftypSize + moovSize;
      expect(_readFourCC(mp4, mdatOffset + 4), equals('mdat'));

      final int expectedPayloadLen =
          keyPayload.length + deltaPayload.length + keyPayload.length;
      expect(_readU32(mp4, mdatOffset), equals(8 + expectedPayloadLen));
      expect(mp4.length, equals(mdatOffset + 8 + expectedPayloadLen));

      // Verify mdat payload bytes match concatenated chunks.
      expect(
        mp4.sublist(mdatOffset + 8),
        equals(<int>[...keyPayload, ...deltaPayload, ...keyPayload]),
      );

      // Walk moov -> trak -> mdia -> minf -> stbl -> stco/stss/stts/stsz.
      final int trakOffset =
          _findBoxOffset(mp4, 'trak', start: ftypSize + 8, end: mdatOffset);
      expect(trakOffset, greaterThan(0));
      final int trakEnd = trakOffset + _readU32(mp4, trakOffset);

      final int tkhdOffset =
          _findBoxOffset(mp4, 'tkhd', start: trakOffset + 8, end: trakEnd);
      expect(tkhdOffset, greaterThan(0));
      final int tkhdSize = _readU32(mp4, tkhdOffset);
      // Width & height are 16.16 fixed-point at the end of tkhd.
      expect(_readU32(mp4, tkhdOffset + tkhdSize - 8), equals(848 << 16));
      expect(_readU32(mp4, tkhdOffset + tkhdSize - 4), equals(480 << 16));

      final int mdiaOffset =
          _findBoxOffset(mp4, 'mdia', start: trakOffset + 8, end: trakEnd);
      final int minfOffset = _findBoxOffset(
        mp4,
        'minf',
        start: mdiaOffset + 8,
        end: mdiaOffset + _readU32(mp4, mdiaOffset),
      );
      final int stblOffset = _findBoxOffset(
        mp4,
        'stbl',
        start: minfOffset + 8,
        end: minfOffset + _readU32(mp4, minfOffset),
      );
      final int stblEnd = stblOffset + _readU32(mp4, stblOffset);

      final int stcoOffset =
          _findBoxOffset(mp4, 'stco', start: stblOffset + 8, end: stblEnd);
      expect(_readU32(mp4, stcoOffset + 16), equals(mdatOffset + 8));

      // stss should list 1-based indices [1, 3].
      final int stssOffset =
          _findBoxOffset(mp4, 'stss', start: stblOffset + 8, end: stblEnd);
      expect(_readU32(mp4, stssOffset + 12), equals(2));
      expect(_readU32(mp4, stssOffset + 16), equals(1));
      expect(_readU32(mp4, stssOffset + 20), equals(3));

      // stts should run-length encode the two 41667us samples and one 50000us sample.
      final int sttsOffset =
          _findBoxOffset(mp4, 'stts', start: stblOffset + 8, end: stblEnd);
      expect(_readU32(mp4, sttsOffset + 12), equals(2)); // 2 entries
      expect(_readU32(mp4, sttsOffset + 16), equals(2)); // count = 2
      expect(_readU32(mp4, sttsOffset + 24), equals(1)); // count = 1

      // stsd -> avc1 dimensions.
      final int stsdOffset =
          _findBoxOffset(mp4, 'stsd', start: stblOffset + 8, end: stblEnd);
      final int avc1Offset = stsdOffset + 16;
      expect(_readFourCC(mp4, avc1Offset + 4), equals('avc1'));
      expect(_readU16(mp4, avc1Offset + 32), equals(848));
      expect(_readU16(mp4, avc1Offset + 34), equals(480));
    });
  });

  group('DeathClipBuffer', () {
    final Uint8List fakeAvcC = Uint8List.fromList(<int>[1, 2, 3, 4]);
    final Uint8List fakeData = Uint8List.fromList(<int>[9, 8, 7]);

    test('trims chunks older than BUFFER_WINDOW_US aligned to keyframe', () {
      final DeathClipBuffer buffer = DeathClipBuffer();
      final int windowSecs = (DeathClipBuffer.BUFFER_WINDOW_US / 1000000).ceil();
      final int totalSecs = windowSecs + 1;
      // Emit (windowSecs + 1) seconds at 1 keyframe per second + mid-second P-frame.
      for (int sec = 0; sec <= totalSecs; sec++) {
        buffer.onEncodedChunk(
          sec == 0 ? fakeAvcC : null,
          fakeData,
          true,
          sec * 1000000,
          41667,
        );
        buffer.onEncodedChunk(
          null,
          fakeData,
          false,
          sec * 1000000 + 500000,
          41667,
        );
      }

      // Latest is (totalSecs + 0.5)s, cutoff is latest - BUFFER_WINDOW_US ->
      // last keyframe <= cutoff is 1_000_000 us.
      expect(buffer.snapshotBestClip(500, 'Boom!'), isTrue);
      final BestDeathClip clip = buffer.bestClip!;
      expect(clip.chunks.first.isKey, isTrue);
      expect(clip.chunks.first.timestampUs, equals(1000000));
      expect(clip.chunks.last.timestampUs, equals(totalSecs * 1000000 + 500000));
    });

    test('only replaces best clip when new score is strictly higher', () {
      final DeathClipBuffer buffer = DeathClipBuffer();
      buffer.onEncodedChunk(
        fakeAvcC,
        fakeData,
        true,
        0,
        41667,
      );

      expect(buffer.snapshotBestClip(400, 'First'), isTrue);
      expect(buffer.snapshotBestClip(400, 'Tie'), isFalse);
      expect(buffer.snapshotBestClip(300, 'Lower'), isFalse);
      expect(buffer.bestClip!.label, equals('First'));

      expect(buffer.snapshotBestClip(900, 'Higher'), isTrue);
      expect(buffer.bestClip!.score, equals(900));
      expect(buffer.bestClip!.label, equals('Higher'));

      final Uint8List? mp4 = buffer.buildBestClipMp4(width: 848, height: 480);
      expect(mp4, isNotNull);
      expect(_readFourCC(mp4!, 4), equals('ftyp'));

      buffer.reset();
      expect(buffer.hasBestClip(), isFalse);
      expect(buffer.bufferedChunkCount, equals(0));
    });
  });
}
