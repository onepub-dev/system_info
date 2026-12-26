import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:system_info2/src/file_utils.dart';
import 'package:system_info2/src/utils.dart';
import 'package:test/test.dart';

String slash(String value) =>
    Platform.isWindows ? value.replaceAll(r'\', '/') : value;

void main() {
  late Directory root;
  late Directory previous;

  setUp(() {
    previous = Directory.current;
    root = Directory.systemTemp.createTempSync('system_info_glob_');
    root = Directory(root.resolveSymbolicLinksSync());
    Directory.current = root;
    Directory('loader.d').createSync();
    File('loader.d/a.conf').writeAsStringSync('/test/lib-a\n');
    File('loader.d/b.conf').writeAsStringSync('/test/lib-b\n');
    File('loader.d/.hidden.conf').writeAsStringSync('/hidden\n');
    File('loader.d/unrelated.txt').writeAsStringSync('not a loader file');
    Directory('lib').createSync();
    File('lib/libc.so.6').createSync();
    File('lib/libc.so.7').createSync();
    File('lib/libc.so').createSync();
    File('lib/other.so.6').createSync();
  });

  tearDown(() {
    Directory.current = previous;
    root.deleteSync(recursive: true);
  });

  test('relative and absolute loader patterns return absolute matches', () {
    final expected = [
      slash(p.join(root.path, 'loader.d', 'a.conf')),
      slash(p.join(root.path, 'loader.d', 'b.conf')),
    ];
    final relative = slash(p.join('loader.d', '*.conf'));
    final absolute = slash(p.join(root.path, 'loader.d', '*.conf'));
    final notified = <String>[];
    expect(FileUtils.glob(relative, notify: notified.add),
        unorderedEquals(expected));
    expect(notified, unorderedEquals(expected));
    expect(FileUtils.glob(absolute), unorderedEquals(expected));
    expect(FileUtils.glob('loader.d/.*.conf'),
        [slash(p.join(root.path, 'loader.d', '.hidden.conf'))]);
    expect(FileUtils.glob('loader.d/{a,b}.conf'), unorderedEquals(expected));
    expect(FileUtils.glob(slash(p.join(root.path, 'loader.d', 'a.conf'))),
        [expected.first]);
    expect(FileUtils.glob('loader.d/*.CONF', caseSensitive: false),
        unorderedEquals(expected));
    expect(FileUtils.glob('loader.d/*.CONF', caseSensitive: true), isEmpty);
  });

  test('libc discovery does not match unversioned or unrelated names', () {
    expect(
        FileUtils.glob(slash(p.join(root.path, 'lib', 'libc.so.*')))
            .map(p.basename),
        unorderedEquals(['libc.so.6', 'libc.so.7']));
  });

  test('missing files and directories yield no matches', () {
    expect(FileUtils.glob('loader.d/*.missing'), isEmpty);
    expect(
        FileUtils.glob(slash(p.join(root.path, 'missing', '*.conf'))), isEmpty);
    expect(FileUtils.glob('loader.d/unrelated.txt/*.conf'), isEmpty);
  });

  test('loader includes resolve relative paths against config directory', () {
    File('ld.so.conf')
        .writeAsStringSync('include loader.d/*.conf\n/test/lib-c\n');
    final paths = <String>[];
    final processed = <String>{};
    parseLdConf(p.join(root.path, 'ld.so.conf'), paths, processed);
    // parseLdConf resolves relative entries against the parent directory. On
    // Windows these POSIX-style values may be rooted locally, so compare
    // the path names rather than native drive prefixes.
    expect(paths.map(p.basename), unorderedEquals(['lib-a', 'lib-b', 'lib-c']));
    expect(processed.map(p.basename), unorderedEquals(['a.conf', 'b.conf']));
  });

  test('loader follows symlinks while retaining the matched path', () {
    Link('loader-link').createSync('loader.d');
    Link('lib/libc.so.8').createSync('libc.so.6');
    Link('lib/libc.so.9').createSync('missing');
    expect(FileUtils.glob('loader-link/*.conf').map(p.basename),
        unorderedEquals(['a.conf', 'b.conf']));
    final matches = FileUtils.glob('lib/libc.so.*');
    expect(matches.map(p.basename),
        unorderedEquals(['libc.so.6', 'libc.so.7', 'libc.so.8', 'libc.so.9']));
    expect(resolveLink(p.join(root.path, 'lib', 'libc.so.8')),
        endsWith('libc.so.6'));
    expect(resolveLink(p.join(root.path, 'lib', 'libc.so.9')), isNull);
  },
      skip: Platform.isWindows
          ? 'Windows symlink creation can require privileges'
          : false);

  test('inaccessible branches do not hide matches in accessible siblings', () {
    final locked = Directory('locked.d')..createSync();
    File('locked.d/private.conf').createSync();
    expect(Process.runSync('chmod', ['000', locked.path]).exitCode, 0);
    try {
      // Some CI contexts run with elevated privileges. Do not pretend an
      // inaccessible branch was exercised in that case.
      try {
        locked.listSync();
        markTestSkipped('Process can list a chmod 000 directory');
        return;
      } on FileSystemException {
        // Expected permission denial for a non-privileged user.
      }
      expect(FileUtils.glob('locked.d/*.conf'), isEmpty);
      expect(FileUtils.glob('*.d/*.conf').map(p.basename),
          unorderedEquals(['a.conf', 'b.conf']));
    } finally {
      expect(Process.runSync('chmod', ['700', locked.path]).exitCode, 0);
    }
  }, skip: Platform.isWindows ? 'POSIX chmod permission fixture' : false);
}
