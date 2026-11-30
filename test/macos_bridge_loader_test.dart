import 'package:flutter_test/flutter_test.dart';

import 'package:sela/main.dart' show resolveMacOsBridgeLibraryPath;

void main() {
  group('resolveMacOsBridgeLibraryPath', () {
    test(
      'resuelve ../Frameworks/libsela_bridge.dylib dentro de sela.app cuando existe',
      () {
        String? checkedPath;
        final result = resolveMacOsBridgeLibraryPath(
          resolvedExecutable: '/Applications/sela.app/Contents/MacOS/sela',
          fileExists: (path) {
            checkedPath = path;
            return true;
          },
        );

        expect(
          checkedPath,
          '/Applications/sela.app/Contents/Frameworks/libsela_bridge.dylib',
        );
        expect(
          result,
          '/Applications/sela.app/Contents/Frameworks/libsela_bridge.dylib',
        );
      },
    );

    test('preserva rutas con espacios al resolver la dylib embebida', () {
      String? checkedPath;
      final result = resolveMacOsBridgeLibraryPath(
        resolvedExecutable:
            '/Users/Test User/My Apps/sela.app/Contents/MacOS/sela',
        fileExists: (path) {
          checkedPath = path;
          return path ==
              '/Users/Test User/My Apps/sela.app/Contents/Frameworks/libsela_bridge.dylib';
        },
      );

      expect(
        checkedPath,
        '/Users/Test User/My Apps/sela.app/Contents/Frameworks/libsela_bridge.dylib',
      );
      expect(
        result,
        '/Users/Test User/My Apps/sela.app/Contents/Frameworks/libsela_bridge.dylib',
      );
    });

    test(
      'devuelve null cuando libsela_bridge.dylib no existe (fallback desarrollo)',
      () {
        var wasChecked = false;
        final result = resolveMacOsBridgeLibraryPath(
          resolvedExecutable:
              '/Users/dev/sela/build/macos/Build/Products/Debug/sela.app/Contents/MacOS/sela',
          fileExists: (path) {
            wasChecked = true;
            return false;
          },
        );

        expect(wasChecked, isTrue);
        expect(result, isNull);
      },
    );

    test('devuelve null cuando resolvedExecutable está vacío', () {
      var wasChecked = false;
      final result = resolveMacOsBridgeLibraryPath(
        resolvedExecutable: '',
        fileExists: (_) {
          wasChecked = true;
          return true;
        },
      );

      expect(wasChecked, isFalse);
      expect(result, isNull);
    });
  });
}
