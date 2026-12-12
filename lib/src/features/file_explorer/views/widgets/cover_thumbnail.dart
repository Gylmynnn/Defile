import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../theme/app_theme.dart';
import '../../utils/album_art.dart';

/// Renders an audio file's embedded album art in the same rounded box used by
/// [ImageThumbnail]. It falls back to [fallback] while the tag is being read
/// and when the file carries no picture, so list scrolling stays instant.
class CoverThumbnail extends StatefulWidget {
  const CoverThumbnail({
    super.key,
    required this.path,
    required this.revision,
    required this.width,
    required this.height,
    required this.fallback,
    this.fit = BoxFit.cover,
  });

  final String path;

  /// Cache-busting fragment, normally the file's modified time.
  final String revision;
  final double width;
  final double height;
  final Widget fallback;
  final BoxFit fit;

  @override
  State<CoverThumbnail> createState() => _CoverThumbnailState();
}

class _CoverThumbnailState extends State<CoverThumbnail> {
  late Future<Uint8List?> _art;

  @override
  void initState() {
    super.initState();
    _art = albumArtFor(widget.path, widget.revision);
  }

  @override
  void didUpdateWidget(CoverThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.revision != widget.revision) {
      _art = albumArtFor(widget.path, widget.revision);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _art,
      builder: (context, snapshot) {
        final Uint8List? bytes = snapshot.data;
        if (bytes == null) return widget.fallback;
        return _CoverBox(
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

class _CoverBox extends StatelessWidget {
  const _CoverBox({
    required this.bytes,
    required this.width,
    required this.height,
    required this.fit,
    required this.fallback,
  });

  final Uint8List bytes;
  final double width;
  final double height;
  final BoxFit fit;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final double radius = width < 24 ? 2.5 : 5;

    // Match ImageThumbnail: decode at 2x the box, capped, so the cover stays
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
