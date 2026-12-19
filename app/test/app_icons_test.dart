import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('temporary launcher and launch images exist at expected sizes', () {
    final expected = <String, int>{
      'android/app/src/main/res/mipmap-mdpi/ic_launcher.png': 48,
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png': 192,
      // Adaptive-icon foregrounds: 108dp canvas per density.
      'android/app/src/main/res/mipmap-mdpi/ic_launcher_foreground.png': 108,
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_foreground.png': 432,
      'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png':
          1024,
    };
    for (final entry in expected.entries) {
      final bytes = File(entry.key).readAsBytesSync();
      expect(bytes.sublist(1, 4), [0x50, 0x4E, 0x47]);
      final width =
          (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
      expect(width, entry.value, reason: entry.key);
    }
    expect(File('docs/icons.md').readAsStringSync(), contains('مؤقت'));
    final adaptive = File(
      'android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml',
    ).readAsStringSync();
    expect(adaptive, contains('@mipmap/ic_launcher_foreground'));
    expect(adaptive, contains('<monochrome'));
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, contains('android:roundIcon="@mipmap/ic_launcher"'));
  });
}
