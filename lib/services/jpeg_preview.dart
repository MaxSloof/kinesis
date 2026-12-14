import 'dart:io';
import 'dart:typed_data';

const _headBytes = 128 * 1024;
const _maxPreviewBytes = 4 * 1024 * 1024;

/// Multi-Picture Format type for a "large thumbnail (full HD equivalent)".
/// Other types, such as phone HDR gain maps, are not previews of the photo.
const _fullHdThumbnail = 0x010002;

/// Reads the ~1620px preview cameras append to their JPEGs, without reading
/// the full-size image. Returns null when [file] has no such preview.
Future<Uint8List?> readJpegPreview(File file) async {
  final input = await file.open();
  try {
    final location = _locatePreview(await input.read(_headBytes));
    if (location == null) return null;
    await input.setPosition(location.offset);
    final preview = await input.read(location.length);
    if (preview.length != location.length ||
        preview[0] != 0xff ||
        preview[1] != 0xd8) {
      return null;
    }
    return _withOrientation(preview, location.orientation);
  } finally {
    await input.close();
  }
}

({int offset, int length, int orientation})? _locatePreview(Uint8List head) {
  try {
    final data = ByteData.sublistView(head);
    if (data.getUint16(0) != 0xffd8) return null;
    var orientation = 1;
    var offset = 2;
    while (head[offset] == 0xff && head[offset + 1] != 0xda) {
      final payload = offset + 4;
      final end = offset + 2 + data.getUint16(offset + 2);
      final marker = head[offset + 1];
      if (marker == 0xe1 && _startsWith(head, payload, 'Exif\x00\x00')) {
        final tiff = payload + 6;
        final endian = _endian(head, tiff);
        final entry = _ifdEntry(data, tiff, endian, 0x0112);
        if (entry != null) orientation = data.getUint16(entry + 8, endian);
      } else if (marker == 0xe2 && _startsWith(head, payload, 'MPF\x00')) {
        final tiff = payload + 4;
        final endian = _endian(head, tiff);
        final entry = _ifdEntry(data, tiff, endian, 0xb002);
        if (entry == null) return null;
        final images = tiff + data.getUint32(entry + 8, endian);
        final imagesEnd = images + data.getUint32(entry + 4, endian);
        for (var image = images; image < imagesEnd; image += 16) {
          final type = data.getUint32(image, endian) & 0xffffff;
          final length = data.getUint32(image + 4, endian);
          if (type != _fullHdThumbnail ||
              length < 2 ||
              length > _maxPreviewBytes) {
            continue;
          }
          return (
            offset: tiff + data.getUint32(image + 8, endian),
            length: length,
            orientation: orientation,
          );
        }
        return null;
      }
      offset = end;
    }
  } on RangeError {
    return null;
  }
  return null;
}

bool _startsWith(Uint8List bytes, int start, String expected) =>
    String.fromCharCodes(bytes, start, start + expected.length) == expected;

Endian _endian(Uint8List bytes, int tiff) =>
    bytes[tiff] == 0x49 ? Endian.little : Endian.big;

/// Offset of the entry for [tag] in the first IFD of the TIFF at [tiff].
int? _ifdEntry(ByteData data, int tiff, Endian endian, int tag) {
  final ifd = tiff + data.getUint32(tiff + 4, endian);
  final count = data.getUint16(ifd, endian);
  for (var index = 0; index < count; index++) {
    final entry = ifd + 2 + index * 12;
    if (data.getUint16(entry, endian) == tag) return entry;
  }
  return null;
}

/// Cameras record the rotation only on the main image, so portrait previews
/// need it added as a leading Exif segment to decode upright.
Uint8List _withOrientation(Uint8List jpeg, int orientation) {
  if (orientation < 2 || orientation > 8) return jpeg;
  return (BytesBuilder(copy: false)
        ..add(const [0xff, 0xd8, 0xff, 0xe1, 0x00, 0x22])
        ..add('Exif\x00\x00MM\x00\x2a'.codeUnits)
        ..add(const [0, 0, 0, 8, 0, 1])
        ..add([0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0])
        ..add(const [0, 0, 0, 0])
        ..add(Uint8List.sublistView(jpeg, 2)))
      .takeBytes();
}
