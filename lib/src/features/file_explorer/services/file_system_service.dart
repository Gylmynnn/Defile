import 'dart:io';

import 'package:defile/src/rust/api/archive.dart' as rust_archive;
import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:defile/src/rust/api/system.dart' as rust_system;
import 'package:path/path.dart' as p;

class FileSystemService {
  Future<List<rust.FileEntry>> listDirectory(String path) {
    return rust.listDirectory(path: path);
  }

  Future<void> openFile(String path) {
    return rust.openFile(path: path);
  }

  Future<List<rust_system.OpenWithApp>> listOpenWithApps(String path) {
    return rust_system.listOpenWithApps(path: path);
  }

  Future<void> openWith(String path, String desktopFile) {
    return rust_system.openWith(path: path, desktopFile: desktopFile);
  }

  Future<String> createDirectory(String parentPath, String directoryName) {
    return rust.createDirectory(
      parentPath: parentPath,
      directoryName: directoryName,
    );
  }

  /// Empty files are plain IO — no dedicated Rust entry needed.
  Future<String> createFile(String parentPath, String fileName) async {
    final String name = fileName.trim();
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      throw ArgumentError('Invalid file name');
    }
    final String path = p.join(parentPath, name);
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('a file with that name already exists');
    }
    final File file = File(path);
    await file.create();
    return file.path;
  }

  Future<String> renameEntry(String sourcePath, String newName) {
    return rust.renameEntry(sourcePath: sourcePath, newName: newName);
  }

  Future<void> deleteEntry(String path) {
    return rust.deleteEntry(path: path);
  }

  Future<void> deleteEntryRecursive(String path) {
    return rust.deleteEntryRecursive(path: path);
  }

  Future<String> moveToTrash(String path) {
    return rust_system.moveToTrash(path: path);
  }

  Future<void> deleteFromTrash(String path) {
    return rust_system.deleteFromTrash(path: path);
  }

  Future<int> emptyTrash() {
    return rust_system.emptyTrash();
  }

  Future<String> restoreFromTrash(String path) {
    return rust_system.restoreFromTrash(path: path);
  }

  Future<void> copyEntry({
    required String sourcePath,
    required String destinationDirectory,
    required String newName,
    bool overwrite = false,
  }) {
    return rust.copyEntry(
      sourcePath: sourcePath,
      destinationDirectory: destinationDirectory,
      newName: newName,
      overwrite: overwrite,
    );
  }

  Stream<rust.TransferByteProgress> copyEntryStream({
    required String sourcePath,
    required String destinationDirectory,
    required String newName,
    bool overwrite = false,
  }) {
    return rust.copyEntryStream(
      sourcePath: sourcePath,
      destinationDirectory: destinationDirectory,
      newName: newName,
      overwrite: overwrite,
    );
  }

  Future<void> moveEntry({
    required String sourcePath,
    required String destinationDirectory,
    required String newName,
    bool overwrite = false,
  }) {
    return rust.moveEntry(
      sourcePath: sourcePath,
      destinationDirectory: destinationDirectory,
      newName: newName,
      overwrite: overwrite,
    );
  }

  Future<void> compressEntries({
    required List<String> paths,
    required String destination,
  }) {
    return rust_archive.compressEntries(paths: paths, destination: destination);
  }

  Stream<rust_archive.ArchiveProgress> compressEntriesStream({
    required List<String> paths,
    required String destination,
  }) {
    return rust_archive.compressEntriesStream(
      paths: paths,
      destination: destination,
    );
  }

  Future<BigInt> extractArchive({
    required String path,
    required String destinationDir,
  }) {
    return rust_archive.extractArchive(
      path: path,
      destinationDir: destinationDir,
    );
  }

  Stream<rust_archive.ArchiveProgress> extractArchiveStream({
    required String path,
    required String destinationDir,
  }) {
    return rust_archive.extractArchiveStream(
      path: path,
      destinationDir: destinationDir,
    );
  }
}
