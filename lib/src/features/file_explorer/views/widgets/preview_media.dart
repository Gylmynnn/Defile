part of 'preview_panel.dart';

class _ImagePreview extends StatefulWidget {
  const _ImagePreview({required this.file});

  final rust.FileEntry file;

  @override
  State<_ImagePreview> createState() => _ImagePreviewState();
}

class _ImagePreviewState extends State<_ImagePreview> {
  /// Source width / height, used to shape the frame to the image. Null until
  /// the header probe returns (or when the format exposes no dimensions), in
  /// which case a neutral 4:3 frame is used.
  double? _aspectRatio;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAspectRatio());
  }

  @override
  void didUpdateWidget(_ImagePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _aspectRatio = null;
      unawaited(_loadAspectRatio());
    }
  }

  Future<void> _loadAspectRatio() async {
    try {
      final ImageMetadata? meta = await readImageMetadata(widget.file.path);
      final int? width = meta?.width;
      final int? height = meta?.height;
      if (!mounted || width == null || height == null || height <= 0) return;
      setState(() => _aspectRatio = width / height);
    } catch (_) {
      // No dimensions available: the default frame shape stands in.
    }
  }

  @override
  Widget build(BuildContext context) {
    // A `Row` (rather than a `Center`) sizes to the picture's height in a
    // loose slot, so the card hugs its top edge and the information card can
    // follow right beneath it. The picture stays horizontally centred.
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: ConstrainedBox(
              // Keep the preview from turning into a tall strip on a tall pane;
              // the frame hugs the image's own shape within this ceiling.
              constraints: const BoxConstraints(maxHeight: 300),
              child: AspectRatio(
                aspectRatio: _aspectRatio ?? 4 / 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.colors.windowDeep,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: context.colors.divider),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        // Decode at the frame's real device-pixel size so the
                        // picture stays sharp on high-DPI displays, instead of
                        // the old fixed 640px cap that upscaled and looked
                        // blurry. The ceiling just keeps a huge photo's bitmap
                        // out of the cache; decoding never upscales past the
                        // source.
                        final double dpr = MediaQuery.devicePixelRatioOf(
                          context,
                        );
                        final int cacheWidth = math.min(
                          (constraints.maxWidth * dpr).ceil(),
                          2048,
                        );
                        return Image.file(
                          File(widget.file.path),
                          cacheWidth: cacheWidth,
                          // The frame already matches the image's aspect ratio,
                          // so `cover` fills it edge to edge without cropping.
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.high,
                          errorBuilder: (context, error, stackTrace) => Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.broken_image,
                                  size: 48,
                                  color: context.colors.textFaint,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Failed to load image',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: context.colors.textFaint,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MediaPlaceholder extends StatelessWidget {
  const _MediaPlaceholder({required this.isVideo});

  final bool isVideo;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isVideo ? Icons.videocam_off : Icons.audio_file_outlined,
              size: 48,
              color: context.colors.textFaint,
            ),
            const SizedBox(height: 12),
            Text(
              isVideo
                  ? 'Video preview unavailable'
                  : 'Audio preview unavailable',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: context.colors.textFaint),
            ),
            const SizedBox(height: 4),
            Text(
              'Open the file with an external player.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: context.colors.textFaint),
            ),
          ],
        ),
      ),
    );
  }
}

/// Audio preview: shows the file's embedded cover art large, mirroring the
/// image preview's rounded frame. Falls back to [_MediaPlaceholder] while the
/// tag is read and when the file carries no art.
class _AudioPreview extends StatefulWidget {
  const _AudioPreview({required this.file});

  final rust.FileEntry file;

  @override
  State<_AudioPreview> createState() => _AudioPreviewState();
}

class _AudioPreviewState extends State<_AudioPreview> {
  Uint8List? _art;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_AudioPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _art = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final String path = widget.file.path;
    final Uint8List? art = await albumArtFor(
      path,
      widget.file.modifiedSeconds.toString(),
    );
    if (!mounted || path != widget.file.path || art == null) return;
    setState(() => _art = art);
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? art = _art;
    if (art == null) return _MediaPlaceholder(isVideo: false);

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: AspectRatio(
                aspectRatio: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.colors.windowDeep,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: context.colors.divider),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        // Decode at the frame's device-pixel size (capped) so
                        // the cover stays crisp without a huge bitmap.
                        final double dpr = MediaQuery.devicePixelRatioOf(
                          context,
                        );
                        final int cacheDimension = math.min(
                          (constraints.maxWidth * dpr).ceil(),
                          1024,
                        );
                        return Image.memory(
                          art,
                          fit: BoxFit.cover,
                          cacheWidth: cacheDimension,
                          cacheHeight: cacheDimension,
                          filterQuality: FilterQuality.high,
                          gaplessPlayback: true,
                          errorBuilder: (context, error, stackTrace) =>
                              _MediaPlaceholder(isVideo: false),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
