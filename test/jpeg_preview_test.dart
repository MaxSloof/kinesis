import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kinesis/services/jpeg_preview.dart';

const _preview = [0xff, 0xd8, 1, 2, 3, 0xff, 0xd9];

/// A camera-style JPEG: Exif orientation, MPF index, image data, preview.
Uint8List _cameraJpeg({int orientation = 1, int type = 0x010002, int? length}) {
  List<int> u16(int v) => [v & 0xff, v >> 8];
  List<int> u32(int v) => [...u16(v & 0xffff), ...u16(v >> 16)];
  const tiffHeader = [0x49, 0x49, 0x2a, 0, 8, 0, 0, 0];
  List<int> segment(int marker, List<int> payload) => [
    0xff, marker, 0, payload.length + 2, ...payload, //
  ];
  final exif = segment(0xe1, [
    ...'Exif\x00\x00'.codeUnits, ...tiffHeader, ...u16(1), //
    ...u16(0x0112), ...u16(3), ...u32(1), ...u32(orientation), ...u32(0),
  ]);
  const image = [0xff, 0xda, 9, 9, 9, 9, 0xff, 0xd9];
  // MPF offsets count from its TIFF header, 8 bytes into the segment.
  const mpfTiffLength = 8 + 2 + 12 + 4 + 32;
  final mpf = segment(0xe2, [
    ...'MPF\x00'.codeUnits, ...tiffHeader, ...u16(1), //
    ...u16(0xb002), ...u16(7), ...u32(32), ...u32(26), ...u32(0),
    ...u32(0x030000), ...u32(0), ...u32(0), ...u32(0),
    ...u32(type), ...u32(length ?? _preview.length),
    ...u32(mpfTiffLength + image.length), ...u32(0),
  ]);
  return Uint8List.fromList([
    0xff, 0xd8, ...exif, ...mpf, ...image, ..._preview, //
  ]);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jpeg_preview_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Uint8List?> read(List<int> bytes) =>
      readJpegPreview(File('${dir.path}/a.jpg')..writeAsBytesSync(bytes));

  test('reads the embedded preview', () async {
    expect(await read(_cameraJpeg()), _preview);
  });

  test('carries the main image rotation over to the preview', () async {
    final preview = (await read(_cameraJpeg(orientation: 8)))!;
    expect(preview.sublist(0, 4), [0xff, 0xd8, 0xff, 0xe1]);
    expect((preview[4] << 8) | preview[5], 34);
    expect(preview[31], 8);
    expect(preview.sublist(38), _preview.sublist(2));
  });

  test('ignores files without a usable preview', () async {
    final jpeg = _cameraJpeg();
    expect(await read(_cameraJpeg(type: 0)), isNull, reason: 'gain map');
    expect(await read(_cameraJpeg(length: 5000)), isNull, reason: 'cut off');
    expect(await read(_cameraJpeg(length: 0xffffffff)), isNull);
    expect(await read(jpeg.sublist(0, 60)), isNull);
    expect(await read([0xff, 0xd8, 0xff, 0xd9]), isNull);
    expect(await read([0x89, 0x50, 0x4e, 0x47]), isNull);
    expect(await read([]), isNull);
  });
}
