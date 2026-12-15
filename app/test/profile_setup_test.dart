import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/assets_data.dart';
import 'package:littlelaw/profile_setup.dart';

void main() {
  test('默认头像包:男/女各 2 张,可解码为 JPEG', () {
    expect(avatarPack.where((c) => !c.female).length, 2);
    expect(avatarPack.where((c) => c.female).length, 2);
    for (final c in avatarPack) {
      final bytes = BuiltinAssets.bytesOf(c.b64);
      expect(bytes.length, greaterThan(10000), reason: c.id);
      expect(bytes[0], 0xFF, reason: c.id); // JPEG SOI
      expect(bytes[1], 0xD8, reason: c.id);
    }
  });

  test('聊天壁纸 4 张 + App icon 可解码', () {
    expect(wallpaperPack.length, 4);
    for (final w in wallpaperPack) {
      expect(BuiltinAssets.bytesOf(w.b64).length, greaterThan(20000));
    }
    expect(BuiltinAssets.bytesOf(appIconB64).length, greaterThan(10000));
  });
}

