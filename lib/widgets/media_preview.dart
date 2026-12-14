import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/media.dart';
import '../services/cr3_preview.dart';
import '../services/jpeg_preview.dart';
import '../services/saf_storage.dart';

/// Widest decode served from a camera's embedded ~1620x1080 preview; its short
/// side still covers this in portrait.
const _maxThumbnailWidth = 1080;

/// Decodes the small preview embedded in a camera JPEG instead of the whole
/// file, which is slow to read from a card. Falls back to the full image.
@visibleForTesting
class ThumbnailFileImage extends FileImage {
  const ThumbnailFileImage(super.file);

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _load(decode),
        scale: key.scale,
        debugLabel: file.path,
      );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final preview = await readJpegPreview(file);
    return decode(
      preview == null
          ? await ui.ImmutableBuffer.fromFilePath(file.path)
          : await ui.ImmutableBuffer.fromUint8List(preview),
    );
  }
}

/// Renders a media thumbnail, falling back to the JPEG preview embedded in a
/// CR3 when no paired JPEG exists.
class MediaPreview extends StatefulWidget {
  const MediaPreview({
    super.key,
    this.preview,
    this.cr3Path,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.placeholder = const SizedBox.shrink(),
    this.loading,
    this.errorPlaceholder,
  });

  /// A known JPEG/image preview, used directly when present.
  final MediaFile? preview;

  /// A CR3 file to extract an embedded preview from when [preview] is null.
  final String? cr3Path;

  final BoxFit fit;
  final int? cacheWidth;
  final Widget placeholder;
  final Widget? loading;
  final Widget? errorPlaceholder;

  @override
  State<MediaPreview> createState() => _MediaPreviewState();
}

class _MediaPreviewState extends State<MediaPreview> {
  Future<File?>? _cr3Future;
  Future<Uint8List?>? _safThumbnailFuture;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(MediaPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cr3Path != widget.cr3Path ||
        oldWidget.preview?.path != widget.preview?.path) {
      _start();
    }
  }

  void _start() {
    _safThumbnailFuture =
        widget.preview != null && SafStorage.isUri(widget.preview!.path)
        ? SafStorage.instance.thumbnail(widget.preview!.path)
        : null;
    _cr3Future = widget.preview == null && widget.cr3Path != null
        ? Cr3PreviewCache.instance.previewFor(widget.cr3Path!)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.preview != null) {
      final thumbnail = _safThumbnailFuture;
      if (thumbnail == null) return _image(widget.preview!.path);
      return FutureBuilder<Uint8List?>(
        future: thumbnail,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null) {
            return snapshot.connectionState == ConnectionState.waiting
                ? widget.loading ?? widget.placeholder
                : widget.errorPlaceholder ?? widget.placeholder;
          }
          return Image.memory(
            bytes,
            fit: widget.fit,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: widget.cacheWidth,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                widget.errorPlaceholder ?? widget.placeholder,
          );
        },
      );
    }
    final future = _cr3Future;
    if (future == null) return widget.placeholder;
    return FutureBuilder<File?>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return widget.loading ?? widget.placeholder;
        }
        final file = snapshot.data;
        if (file == null) return widget.placeholder;
        return _image(file.path);
      },
    );
  }

  Widget _image(String path) {
    final file = File(path);
    final cacheWidth = widget.cacheWidth;
    return Image(
      image: ResizeImage.resizeIfNeeded(
        cacheWidth,
        null,
        cacheWidth != null && cacheWidth <= _maxThumbnailWidth
            ? ThumbnailFileImage(file)
            : FileImage(file),
      ),
      fit: widget.fit,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => widget.errorPlaceholder ?? widget.placeholder,
    );
  }
}
