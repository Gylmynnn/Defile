import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../theme/app_theme.dart';

/// Renders in-memory image bytes — album art, a video's first frame, ... — in
/// the same rounded box as `ImageThumbnail`. While [load] is pending, or when
/// it resolves to null, [fallback] is shown so lists stay instant.
class MemoryThumbnail extends StatefulWidget {
  const MemoryThumbnail({
    super.key,
    required this.load,
    required this.cacheKey,
    required this.width,
    required this.height,
    required this.fallback,
    this.fit = BoxFit.cover,
  });

  final Future<Uint8List?> Function() load;

  /// Identity of [load]'s input (normally path + mtime). When it changes the
  /// bytes are re-read; the closure itself is never compared.
  final Object cacheKey;
  final double width;
  final double height;
  final Widget fallback;
  final BoxFit fit;

  @override
  State<MemoryThumbnail> createState() => _MemoryThumbnailState();
}

class _MemoryThumbnailState extends State<MemoryThumbnail> {
  late Future<Uint8List?> _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = widget.load();
  }

  @override
  void didUpdateWidget(MemoryThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheKey != widget.cacheKey) {
      _bytes = widget.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snapshot) {
        final Uint8List? bytes = snapshot.data;
        if (bytes == null) return widget.fallback;
        return MemoryThumbnailBox(
          bytes: bytes,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          fallback: widget.fallback,
        );
      },
    );
  }
}

/// The rounded, bordered frame shared by memory-backed thumbnails.
class MemoryThumbnailBox extends StatelessWidget {
  const MemoryThumbnailBox({
    super.key,
    required this.bytes,
    required this.width,
    required this.height,
    required this.fallback,
    this.fit = BoxFit.cover,
  });

  final Uint8List bytes;
  final double width;
  final double height;
  final Widget fallback;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final double radius = width < 24 ? 2.5 : 5;

    // Match ImageThumbnail: decode at 2x the box, capped, so the art stays
    // crisp without parking a full-resolution bitmap in the image cache.
    final int cacheDimension = math.min(
      (math.max(width, height) * dpr * 2).round(),
      256,
    );

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: colors.border),
        color: colors.surfaceHigh,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1),
        child: Image.memory(
          bytes,
          width: width,
          height: height,
          fit: fit,
          cacheWidth: cacheDimension,
          cacheHeight: cacheDimension,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => Center(child: fallback),
        ),
      ),
    );
  }
}
