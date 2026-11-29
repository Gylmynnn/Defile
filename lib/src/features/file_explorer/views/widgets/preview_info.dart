part of 'preview_panel.dart';

/// Everything the INFORMATION card needs, resolved once per selected file.
class _PreviewDetails {
  const _PreviewDetails({
    required this.kind,
    this.sizeBytes,
    this.width,
    this.height,
    this.colorProfile,
    this.createdSeconds = 0,
    this.modifiedSeconds = 0,
    this.location = '',
  });

  final String kind;
  final BigInt? sizeBytes;
  final int? width;
  final int? height;
  final String? colorProfile;
  final int createdSeconds;
  final int modifiedSeconds;
  final String location;
}

/// File metadata card shown under every preview: a bold name, a `type · size`
/// subtitle, and the INFORMATION rows.
class PreviewInfoCard extends StatefulWidget {
  const PreviewInfoCard({
    super.key,
    required this.file,
    this.showDivider = true,
  });

  final rust.FileEntry file;

  /// Whether to draw the separator along the top edge. Disabled when the card
  /// sits against a pane divider that already separates it.
  final bool showDivider;

  @override
  State<PreviewInfoCard> createState() => _PreviewInfoCardState();
}

class _PreviewInfoCardState extends State<PreviewInfoCard> {
  _PreviewDetails? _details;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PreviewInfoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _details = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final String path = widget.file.path;
    final _PreviewDetails details = await _loadDetails(widget.file);
    if (!mounted || widget.file.path != path) return;
    setState(() => _details = details);
  }

  _PreviewDetails get _resolved => _details ?? _syncDetails(widget.file);

  @override
  Widget build(BuildContext context) {
    final _PreviewDetails details = _resolved;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: widget.showDivider
            ? Border(top: BorderSide(color: context.colors.divider))
            : null,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.file.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                height: 1.25,
                color: context.colors.textStrong,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _subtitle(details),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: context.colors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Container(height: 1, color: context.colors.divider),
            const SizedBox(height: 14),
            Text(
              'INFORMATION',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 1,
                color: context.colors.textFaint,
              ),
            ),
            const SizedBox(height: 6),
            ..._buildRows(context, details),
          ],
        ),
      ),
    );
  }

  String _subtitle(_PreviewDetails details) {
    final BigInt? size = details.sizeBytes;
    if (widget.file.isDirectory || size == null) return details.kind;
    return '${details.kind} · ${formatBytes(size)}';
  }

  List<Widget> _buildRows(BuildContext context, _PreviewDetails details) {
    final List<Widget> rows = <Widget>[
      _InfoLine(label: 'Kind', value: details.kind),
    ];

    final BigInt? size = details.sizeBytes;
    if (size != null) {
      rows.add(
        _InfoLine(
          label: 'Size',
          value: '${formatThousands(size)} bytes (${formatBytes(size)})',
        ),
      );
    }

    if (details.width != null && details.height != null) {
      rows.add(
        _InfoLine(
          label: 'Dimensions',
          value: '${details.width} × ${details.height} px',
        ),
      );
    }

    final String? profile = details.colorProfile;
    if (profile != null && profile.isNotEmpty) {
      rows.add(_InfoLine(label: 'Color Profile', value: profile));
    }

    if (details.createdSeconds > 0) {
      rows.add(
        _InfoLine(label: 'Created', value: formatDate(details.createdSeconds)),
      );
    }

    if (details.modifiedSeconds > 0) {
      rows.add(
        _InfoLine(label: 'Modified', value: formatDate(details.modifiedSeconds)),
      );
    }

    if (details.location.isNotEmpty) {
      rows.add(_InfoLine(label: 'Where', value: details.location));
    }

    return rows;
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11.5, color: context.colors.textFaint),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 11.5,
                color: context.colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Synchronous fallback so the card renders instantly from the listed entry
/// before the async probe returns.
_PreviewDetails _syncDetails(rust.FileEntry file) {
  return _PreviewDetails(
    kind: _previewKindLabel(file.name, isDirectory: file.isDirectory),
    sizeBytes: file.isDirectory ? null : file.sizeBytes,
    modifiedSeconds: file.modifiedSeconds.toInt(),
    location: _locationLabel(file.path),
  );
}

Future<_PreviewDetails> _loadDetails(rust.FileEntry file) async {
  int createdSeconds = 0;
  int modifiedSeconds = file.modifiedSeconds.toInt();
  BigInt? sizeBytes = file.isDirectory ? null : file.sizeBytes;

  try {
    final FileStat stat = await File(file.path).stat();
    if (!file.isDirectory) sizeBytes = BigInt.from(stat.size);
    if (modifiedSeconds <= 0) {
      modifiedSeconds = stat.modified.millisecondsSinceEpoch ~/ 1000;
    }
  } catch (_) {
    // Fall back to the values already carried by the FileEntry.
  }

  // `dart:io` has no birth time, but the Rust layer reads it through statx.
  // Only files: getEntryProperties walks directory trees, which a single-click
  // preview must not trigger on a huge folder.
  if (!file.isDirectory) {
    try {
      final rust_properties.EntryProperties properties =
          await rust_properties.getEntryProperties(path: file.path);
      final int created = properties.createdSeconds.toInt();
      if (created > 0) createdSeconds = created;
      final int modified = properties.modifiedSeconds.toInt();
      if (modified > 0) modifiedSeconds = modified;
      if (sizeBytes == null || sizeBytes == BigInt.zero) {
        sizeBytes = properties.sizeBytes;
      }
    } catch (_) {
      // Metadata cleanup races are harmless; the FileEntry values stand in.
    }
  }

  int? width;
  int? height;
  String? colorProfile;
  if (file.isFile && isRasterImageFile(file.name)) {
    final ImageMetadata? metadata = await readImageMetadata(file.path);
    width = metadata?.width;
    height = metadata?.height;
    colorProfile = metadata?.colorProfile;
  }

  return _PreviewDetails(
    kind: _previewKindLabel(file.name, isDirectory: file.isDirectory),
    sizeBytes: sizeBytes,
    width: width,
    height: height,
    colorProfile: colorProfile,
    createdSeconds: createdSeconds,
    modifiedSeconds: modifiedSeconds,
    location: _locationLabel(file.path),
  );
}

String _previewKindLabel(String name, {required bool isDirectory}) {
  if (isDirectory) return 'Folder';

  final String extension = fileExtension(name);
  if (extension.isEmpty) return 'File';

  if (kRasterImageExtensions.contains(extension)) {
    return '${_displayExtension(extension)} Image';
  }
  if (kVideoExtensions.contains(extension)) {
    return '${_displayExtension(extension)} Video';
  }
  if (kAudioExtensions.contains(extension)) {
    return '${_displayExtension(extension)} Audio';
  }

  switch (extension) {
    case 'pdf':
      return 'PDF Document';
    case 'txt' || 'md' || 'rtf' || 'log':
      return 'Text Document';
    case 'doc' || 'docx' || 'odt':
      return 'Word Document';
    case 'xls' || 'xlsx' || 'ods' || 'csv':
      return 'Spreadsheet';
    case 'ppt' || 'pptx' || 'odp':
      return 'Presentation';
  }

  if (kArchiveExtensions.contains(extension)) return 'Archive';
  if (kCodeExtensions.contains(extension)) {
    return '${_displayExtension(extension)} Source';
  }

  return '${_displayExtension(extension)} File';
}

String _displayExtension(String extension) {
  if (extension == 'jpg' || extension == 'jpeg') return 'JPEG';
  return extension.toUpperCase();
}

String _locationLabel(String path) {
  final String directory = p.dirname(path);
  final String home = _homeDirectory();

  if (home.isNotEmpty) {
    if (directory == home) return '~';
    if (directory.startsWith('$home/')) {
      return '~${directory.substring(home.length)}';
    }
  }

  return directory;
}

String _homeDirectory() {
  if (Get.isRegistered<FileExplorerController>()) {
    final String home = Get.find<FileExplorerController>().homePath.value;
    if (home.isNotEmpty) return home;
  }
  return Platform.environment['HOME'] ?? '';
}