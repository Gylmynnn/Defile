import 'dart:io';

// NOTE
// Registers Defile as the system's folder handler so `xdg-open <directory>`
// launches it. Works entirely at the user level: a desktop entry is written
// to `~/.local/share/applications` and associated with `inode/directory`
// through `xdg-mime` — no root required.

class DefaultFileManagerService {
  static const String desktopFileName = 'defile.desktop';
  static const String _mimeType = 'inode/directory';

  bool get isSupported => Platform.isLinux;

  String get desktopFilePath {
    final String home = Platform.environment['HOME'] ?? '~';
    return '$home/.local/share/applications/$desktopFileName';
  }

  Future<String?> queryDefault() async {
    if (!isSupported) return null;
    try {
      final ProcessResult result = await Process.run('xdg-mime', <String>[
        'query',
        'default',
        _mimeType,
      ]);
      if (result.exitCode != 0) return null;
      final String value = (result.stdout as String).trim();
      return value.isEmpty ? null : value;
    } on ProcessException {
      return null;
    }
  }

  Future<bool> isDefault() async => await queryDefault() == desktopFileName;

  Future<void> setAsDefault() async {
    final File file = File(desktopFilePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(entryContents(_executableForEntry()));

    final File dbusServiceFile = File(fileManager1ServiceFilePath);
    await dbusServiceFile.parent.create(recursive: true);
    await dbusServiceFile.writeAsString(
      fileManager1ServiceContents(_executableForEntry()),
    );

    await Process.run('update-desktop-database', <String>[file.parent.path]);

    final ProcessResult result = await Process.run('xdg-mime', <String>[
      'default',
      desktopFileName,
      _mimeType,
    ]);
    if (result.exitCode != 0) {
      throw Exception('xdg-mime failed: ${result.stderr}');
    }

    await Process.run('dbus-send', <String>[
      '--session',
      '--type=method_call',
      '--dest=org.freedesktop.DBus',
      '/org/freedesktop/DBus',
      'org.freedesktop.DBus.ReloadConfig',
    ]);

    final String? current = await queryDefault();
    if (current != desktopFileName) {
      throw Exception('still handled by ${current ?? 'no handler'}');
    }
  }

  String _executableForEntry() {
    return Platform.environment['APPIMAGE'] ?? Platform.resolvedExecutable;
  }

  String get fileManager1ServiceFilePath {
    final String home = Platform.environment['HOME'] ?? '~';
    return '$home/.local/share/dbus-1/services/org.freedesktop.FileManager1.service';
  }

  String fileManager1ServiceContents(String executablePath) =>
    '''
        [D-BUS Service]
        Name=org.freedesktop.FileManager1
        Exec=${_execValue(executablePath)} --dbus-file-manager1
    ''';

  String _execValue(String path) {
    final RegExp needsQuoting = RegExp(r'''[\s"'<>|;#$&`()\\*?]''');
    if (!needsQuoting.hasMatch(path)) {
      return path;
    }
    final String escaped = path.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"$escaped"';
  }

  String entryContents(String executablePath) =>
    '''
        [Desktop Entry]
        Type=Application
        Name=Defile
        GenericName=File Manager
        Comment=Browse and manage files and folders
        Exec=${_execValue(executablePath)} %u
        Terminal=false
        Categories=System;FileTools;FileManager;
        MimeType=inode/directory;
        StartupWMClass=defile
    ''';
}
