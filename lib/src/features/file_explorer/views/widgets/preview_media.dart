part of 'preview_panel.dart';

const int _previewDecodeStep = 128;
const int _previewDecodeMaxExtent = 1536;

/// Quantizes a 2x-supersampled decode extent to [_previewDecodeStep] (capped at
/// [_previewDecodeMaxExtent]) so the GPU's mipmapped filter downscales cleanly
/// without re-decoding on every pixel of a panel resize drag.
@visibleForTesting
int previewDecodeExtent(double logicalExtent, double devicePixelRatio) {
  if (!logicalExtent.isFinite || logicalExtent <= 0) {
    return _previewDecodeStep;
  }
  final int target = (logicalExtent * devicePixelRatio * 2).ceil();
  final int bucketed =
      ((target + _previewDecodeStep - 1) ~/ _previewDecodeStep) *
      _previewDecodeStep;
  return bucketed.clamp(_previewDecodeStep, _previewDecodeMaxExtent);
}

@visibleForTesting
int? cappedPreviewSourceExtent(int targetExtent, int? sourceExtent) {
  if (sourceExtent != null &&
      sourceExtent > 0 &&
      targetExtent >= sourceExtent) {
    return null;
  }
  return targetExtent;
}

class _ImagePreview extends StatefulWidget {
  const _ImagePreview({required this.file});

  final rust.FileEntry file;

  @override
  State<_ImagePreview> createState() => _ImagePreviewState();
}

class _ImagePreviewState extends State<_ImagePreview> {
  /// Source dimensions read from the file header, used both to shape the frame
  /// to the image's aspect ratio and to avoid upscaling small sources.
  int? _sourceWidth;
  int? _sourceHeight;
  bool _resolvingDimensions = true;
  int _loadToken = 0;

  double? get _aspectRatio {
    final int? width = _sourceWidth;
    final int? height = _sourceHeight;
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return width / height;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadDimensions());
  }

  @override
  void didUpdateWidget(_ImagePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path ||
        oldWidget.file.modifiedSeconds != widget.file.modifiedSeconds) {
      _sourceWidth = null;
      _sourceHeight = null;
      _resolvingDimensions = true;
      unawaited(_loadDimensions());
    }
  }

  Future<void> _loadDimensions() async {
    final int token = ++_loadToken;
    final String path = widget.file.path;
    try {
      final (int, int)? size = await readImageDimensions(path);
      if (!mounted || token != _loadToken || path != widget.file.path) return;
      setState(() {
        _sourceWidth = size?.$1;
        _sourceHeight = size?.$2;
        _resolvingDimensions = false;
      });
    } catch (_) {
      if (!mounted || token != _loadToken || path != widget.file.path) return;
      setState(() => _resolvingDimensions = false);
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
                    child: _resolvingDimensions
                        ? const SizedBox.shrink()
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final double dpr = MediaQuery.devicePixelRatioOf(
                                context,
                              );
                              final int targetWidth = previewDecodeExtent(
                                constraints.maxWidth,
                                dpr,
                              );
                              final int? cacheWidth = cappedPreviewSourceExtent(
                                targetWidth,
                                _sourceWidth,
                              );
                              return Image.file(
                                File(widget.file.path),
                                key: ValueKey<String>(
                                  '${widget.file.path}:${widget.file.modifiedSeconds}',
                                ),
                                cacheWidth: cacheWidth,
                                // The frame already matches the image's aspect ratio,
                                // so `cover` fills it edge to edge without cropping.
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.medium,
                                gaplessPlayback: true,
                                errorBuilder: (context, error, stackTrace) =>
                                    Center(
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
  int? _artWidth;
  int? _artHeight;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_AudioPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path ||
        oldWidget.file.modifiedSeconds != widget.file.modifiedSeconds) {
      _art = null;
      _artWidth = null;
      _artHeight = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final int token = ++_loadToken;
    final String path = widget.file.path;
    final Uint8List? art = await albumArtFor(
      path,
      widget.file.modifiedSeconds.toString(),
    );
    if (!mounted ||
        token != _loadToken ||
        path != widget.file.path ||
        art == null) {
      return;
    }
    final (int, int)? size = await readMemoryImageDimensions(art);
    if (!mounted || token != _loadToken || path != widget.file.path) return;
    setState(() {
      _art = art;
      _artWidth = size?.$1;
      _artHeight = size?.$2;
    });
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
                        final double dpr = MediaQuery.devicePixelRatioOf(
                          context,
                        );
                        final int targetExtent = previewDecodeExtent(
                          constraints.maxWidth,
                          dpr,
                        );
                        final bool isLandscape =
                            _artWidth != null &&
                            _artHeight != null &&
                            _artWidth! > _artHeight!;
                        // Size only the shorter axis so `BoxFit.cover` never
                        // stretches non-square art or upscales either side.
                        final int? cacheWidth = isLandscape
                            ? null
                            : cappedPreviewSourceExtent(
                                targetExtent,
                                _artWidth,
                              );
                        final int? cacheHeight = isLandscape
                            ? cappedPreviewSourceExtent(
                                targetExtent,
                                _artHeight,
                              )
                            : null;
                        return Image.memory(
                          art,
                          key: ValueKey<String>(
                            '${widget.file.path}:${widget.file.modifiedSeconds}',
                          ),
                          fit: BoxFit.cover,
                          cacheWidth: cacheWidth,
                          cacheHeight: cacheHeight,
                          filterQuality: FilterQuality.medium,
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

/// Video preview: the first frame extracted with ffmpeg, shaped to the frame's
/// own aspect ratio. It reuses the image preview's decode sizing so the frame
/// stays crisp, and falls back to [_MediaPlaceholder] once extraction fails or
/// finds no decodable frame.
class _VideoPreview extends StatefulWidget {
  const _VideoPreview({required this.file});

  final rust.FileEntry file;

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<_VideoPreview> {
  Uint8List? _frame;
  int? _frameWidth;
  int? _frameHeight;
  bool _loading = true;
  int _loadToken = 0;

  double get _aspectRatio {
    final int? width = _frameWidth;
    final int? height = _frameHeight;
    if (width != null && height != null && height > 0) {
      return width / height;
    }
    return 16 / 9;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_VideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path ||
        oldWidget.file.modifiedSeconds != widget.file.modifiedSeconds) {
      _frame = null;
      _frameWidth = null;
      _frameHeight = null;
      _loading = true;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final int token = ++_loadToken;
    final String path = widget.file.path;
    Uint8List? frame;
    (int, int)? size;
    try {
      frame = await videoFrameFor(path, widget.file.modifiedSeconds.toString());
      if (frame != null) size = await readMemoryImageDimensions(frame);
    } catch (_) {
      // Keep the placeholder when the frame cannot be read.
    }
    if (!mounted || token != _loadToken || path != widget.file.path) return;
    setState(() {
      _frame = frame;
      _frameWidth = size?.$1;
      _frameHeight = size?.$2;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    final Uint8List? frame = _frame;
    if (frame == null) return _MediaPlaceholder(isVideo: true);

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: AspectRatio(
                aspectRatio: _aspectRatio,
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
                        final double dpr = MediaQuery.devicePixelRatioOf(
                          context,
                        );
                        final int targetWidth = previewDecodeExtent(
                          constraints.maxWidth,
                          dpr,
                        );
                        final int? cacheWidth = cappedPreviewSourceExtent(
                          targetWidth,
                          _frameWidth,
                        );
                        return Image.memory(
                          frame,
                          key: ValueKey<String>(
                            '${widget.file.path}:${widget.file.modifiedSeconds}',
                          ),
                          cacheWidth: cacheWidth,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          gaplessPlayback: true,
                          errorBuilder: (context, error, stackTrace) =>
                              _MediaPlaceholder(isVideo: true),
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
