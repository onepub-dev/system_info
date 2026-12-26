import 'dart:collection';
import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:path/path.dart' as pathos;

import 'file_path.dart';

class FileList extends Object with ListMixin<String> {
  final Directory directory;
  final bool _caseSensitive;
  final void Function(String path)? _notify;
  final String _pattern;
  late final List<String> _files;

  /// Creates a file list for [pattern], relative to [directory] if necessary.
  FileList(
    this.directory,
    String pattern, {
    bool? caseSensitive,
    void Function(String path)? notify,
  })  : _caseSensitive = caseSensitive ?? !Platform.isWindows,
        _notify = notify,
        _pattern = FilePath.expand(pattern) {
    // Preserve the eager listing and notification behaviour.
    _files = _getFiles();
  }

  @override
  int get length => _files.length;

  @override
  set length(int length) => throw UnsupportedError('length=');

  @override
  String operator [](int index) => _files[index];

  @override
  void operator []=(int index, String value) => throw UnsupportedError('[]=');

  List<String> _getFiles() {
    final pattern = _pattern;
    final directoryOnly = pattern.endsWith('/');
    final result = <String>[];

    void add(String path) {
      if (directoryOnly && !Directory(path).existsSync()) {
        return;
      }
      var normalized = Platform.isWindows ? path.replaceAll(r'\', '/') : path;
      if (directoryOnly && !normalized.endsWith('/')) {
        normalized += '/';
      }
      result.add(normalized);
      _notify?.call(normalized);
    }

    if (pattern.contains('**')) {
      // Let the maintained package handle cross-directory wildcard syntax.
      // The Linux loader uses ordinary (non-recursive) include patterns.
      final glob = Glob(pattern, caseSensitive: _caseSensitive);
      try {
        for (final entry in glob.listSync(root: directory.path)) {
          add(entry.path);
        }
      } on FileSystemException {
        // Listing a missing or inaccessible location is an empty result.
      }
      return result;
    }

    final root = pathos.rootPrefix(pattern);
    final parts = pathos.split(pattern);
    final start = root.isEmpty ? directory.path : root;
    if (root.isNotEmpty) {
      parts.removeAt(0);
    }

    // Construct each segment matcher separately, so an inaccessible directory
    // cannot hide all the other matching siblings. Literal directories are
    // traversed without enumerating their parent (which may not be readable).
    final matchers = [
      for (final part in parts)
        Glob(part, context: pathos.posix, caseSensitive: _caseSensitive),
    ];

    void visit(String path, int index) {
      if (index == parts.length) {
        FileSystemEntityType type;
        try {
          type = FileSystemEntity.typeSync(path, followLinks: false);
        } on FileSystemException {
          return;
        }
        if (type != FileSystemEntityType.notFound) {
          add(path);
        }
        return;
      }
      if (!Directory(path).existsSync()) {
        return;
      }
      final part = parts[index];
      final matcher = matchers[index];
      final literal = !RegExp(r'[*?\[\]{}\\]').hasMatch(part);
      if (literal &&
          (_caseSensitive != Platform.isWindows ||
              part == '.' ||
              part == '..')) {
        visit(pathos.join(path, part), index + 1);
        return;
      }
      List<FileSystemEntity> entries;
      try {
        entries = Directory(path).listSync();
      } on FileSystemException {
        // A missing or inaccessible branch contributes no results.
        return;
      }
      for (final entry in entries) {
        final name = pathos.basename(entry.path);
        // Shell-style '*' does not implicitly match hidden entries. The
        // discontinued package had this behaviour, unlike package:glob.
        if (part.startsWith('*') && name.startsWith('.')) {
          continue;
        }
        if (matcher.matches(name)) {
          visit(entry.path, index + 1);
        }
      }
    }

    visit(start, 0);
    return result;
  }
}
