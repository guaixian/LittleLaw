/// llcrypto 原生构建 hook(Dart native assets)。
///
/// 策略:尽力用 cargo 构建 ../../native/llcrypto 并注册为 code asset;
/// 任何环节失败(无 Rust 工具链、目标未安装且无法下载、Android 无 NDK、
/// 交叉链接失败)都不让构建失败——不注册 asset,Dart 侧 NativeCrypto
/// 探测不到原生库时自动回退纯 Dart/Isolate 实现。功能不中断,只是慢一些。
///
/// 注:hook 运行在半密封环境,自定义环境变量会被剥离;cargo 从 PATH
/// 或 $HOME/workspace/tools/cargo/bin、$HOME/.cargo/bin 查找,
/// Android NDK 从 ANDROID_HOME/ANDROID_NDK_HOME 等标准变量定位
/// (这些在 hook 环境白名单内)。
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    try {
      await _buildNative(input, output);
    } catch (e) {
      // 回退而非失败:原生只是加速层。
      stderr.writeln('[llcrypto] native build skipped, Dart fallback: $e');
    }
  });
}

Future<void> _buildNative(BuildInput input, BuildOutputBuilder output) async {
  final code = input.config.code;
  final triple = _rustTriple(code);
  if (triple == null) {
    throw UnsupportedError(
        'no rust triple for ${code.targetOS.name}/${code.targetArchitecture.name}');
  }
  final crateDir =
      Directory.fromUri(input.packageRoot.resolve('../native/llcrypto/'));
  if (!crateDir.existsSync()) {
    throw StateError('crate not found: ${crateDir.path}');
  }
  output.dependencies.add(crateDir.uri.resolve('Cargo.toml'));
  output.dependencies.add(crateDir.uri.resolve('src/lib.rs'));

  final cargo = _findTool('cargo');
  if (cargo == null) throw StateError('cargo not found');

  await _ensureTarget(triple, cargo);

  final targetDir = Directory.fromUri(
      input.outputDirectory.resolve('llcrypto-target/'));
  final buildEnv = <String, String>{
    ..._toolEnv(cargo),
    'CARGO_TARGET_DIR': targetDir.path,
  };
  _configureAndroidLinker(code, triple, buildEnv);
  _configureAppleDeployment(code, buildEnv);

  final result = await Process.run(
    cargo,
    ['build', '--release', '--target', triple],
    workingDirectory: crateDir.path,
    environment: buildEnv,
  ).timeout(const Duration(minutes: 15));
  if (result.exitCode != 0) {
    throw StateError(
        'cargo build failed (${result.exitCode}): ${_tail(result.stderr)}');
  }

  final libName = _libFileName(code.targetOS);
  final built = File(
      '${targetDir.path}/$triple/release/$libName');
  if (!built.existsSync()) {
    throw StateError('built library missing: ${built.path}');
  }
  // 拷到 outputDirectory 稳定位置再注册。
  final dest = File.fromUri(input.outputDirectory.resolve(libName));
  await built.copy(dest.path);
  output.assets.code.add(
    CodeAsset(
      package: 'littlelaw_core',
      name: 'src/native/llcrypto_bindings.dart',
      linkMode: DynamicLoadingBundled(),
      file: dest.uri,
    ),
  );
  stderr.writeln('[llcrypto] native asset built for $triple');
}

String? _rustTriple(CodeConfig code) {
  final os = code.targetOS;
  final arch = code.targetArchitecture;
  if (os == OS.linux) {
    if (arch == Architecture.x64) return 'x86_64-unknown-linux-gnu';
    if (arch == Architecture.arm64) return 'aarch64-unknown-linux-gnu';
  } else if (os == OS.windows) {
    if (arch == Architecture.x64) return 'x86_64-pc-windows-msvc';
    if (arch == Architecture.arm64) return 'aarch64-pc-windows-msvc';
  } else if (os == OS.macOS) {
    if (arch == Architecture.arm64) return 'aarch64-apple-darwin';
    if (arch == Architecture.x64) return 'x86_64-apple-darwin';
  } else if (os == OS.android) {
    if (arch == Architecture.arm64) return 'aarch64-linux-android';
    if (arch == Architecture.arm) return 'armv7-linux-androideabi';
    if (arch == Architecture.x64) return 'x86_64-linux-android';
  } else if (os == OS.iOS) {
    final sim = code.iOS.targetSdk == IOSSdk.iPhoneSimulator;
    if (arch == Architecture.arm64) {
      return sim ? 'aarch64-apple-ios-sim' : 'aarch64-apple-ios';
    }
    if (arch == Architecture.x64 && sim) return 'x86_64-apple-ios';
  }
  return null;
}

String _libFileName(OS os) {
  if (os == OS.windows) return 'llcrypto.dll';
  if (os == OS.macOS || os == OS.iOS) return 'libllcrypto.dylib';
  return 'libllcrypto.so';
}

String? _findTool(String name) {
  final env = Platform.environment;
  final exe = Platform.isWindows ? '$name.exe' : name;
  final candidates = <String>[];
  final pathEnv = env['PATH'] ?? '';
  for (final dir in pathEnv.split(Platform.isWindows ? ';' : ':')) {
    if (dir.isNotEmpty) candidates.add('$dir/$exe');
  }
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
  if (home.isNotEmpty) {
    candidates.add('$home/workspace/tools/cargo/bin/$exe');
    candidates.add('$home/.cargo/bin/$exe');
  }
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  return null;
}

/// 目标未安装时尝试 rustup target add(CI runner 通常预装 rustup,
/// 桌面目标多已就绪;移动目标需联网下载,失败则回退)。
Future<void> _ensureTarget(String triple, String cargo) async {
  final rustup = _findTool('rustup');
  if (rustup == null) return; // 无 rustup:直接试 cargo,失败回退
  try {
    final env = _toolEnv(cargo);
    final list = await Process.run(
      rustup,
      ['target', 'list', '--installed'],
      environment: env,
    ).timeout(const Duration(minutes: 2));
    if ('${list.stdout}'.split('\n').map((s) => s.trim()).contains(triple)) {
      return;
    }
    stderr.writeln('[llcrypto] rustup target add $triple ...');
    final add = await Process.run(
      rustup,
      ['target', 'add', triple],
      environment: env,
    ).timeout(const Duration(minutes: 10));
    if (add.exitCode != 0) {
      // 不放弃:宿主目标可能已可用,cargo 构建给出最终结果。
      stderr.writeln(
          '[llcrypto] rustup target add failed, trying cargo anyway: '
          '${_tail(add.stderr)}');
    }
  } catch (_) {
    // rustup 不可用不致命,cargo 构建会给出最终结果。
  }
}

/// cargo/rustup 位于 <root>/cargo/bin 时,推导 CARGO_HOME=<root>/cargo、
/// RUSTUP_HOME=<root>/rustup(本机工具链装在 ~/workspace/tools 下且
/// 未必设置环境变量)。已显式设置的环境变量优先。
Map<String, String> _toolEnv(String cargoPath) {
  final env = {...Platform.environment};
  final binDir = File(cargoPath).parent;
  if (binDir.path.endsWith('cargo/bin') ||
      binDir.path.endsWith(r'cargo\bin')) {
    final cargoHome = binDir.parent.path;
    env.putIfAbsent('CARGO_HOME', () => cargoHome);
    final rustupHome = '${File(cargoHome).parent.path}/rustup';
    if (Directory(rustupHome).existsSync()) {
      env.putIfAbsent('RUSTUP_HOME', () => rustupHome);
    }
  }
  return env;
}

/// Android 交叉链接需要 NDK clang。找不到 NDK 就抛错回退,
/// 而不是让 cargo 产出无法链接的半成品。
void _configureAndroidLinker(
    CodeConfig code, String triple, Map<String, String> env) {
  if (code.targetOS != OS.android) return;
  final ndk = env['ANDROID_NDK_HOME'] ??
      env['ANDROID_NDK_ROOT'] ??
      env['NDK_HOME'] ??
      _findNdkInSdk(env);
  if (ndk == null) {
    throw StateError('Android NDK not found (set ANDROID_NDK_HOME)');
  }
  final api = code.android.targetNdkApi;
  final hostTag = Platform.isWindows
      ? 'windows-x86_64'
      : Platform.isMacOS
          ? 'darwin-x86_64'
          : 'linux-x86_64';
  final clangPrefix = switch (triple) {
    'aarch64-linux-android' => 'aarch64-linux-android$api',
    'armv7-linux-androideabi' => 'armv7a-linux-androideabi$api',
    'x86_64-linux-android' => 'x86_64-linux-android$api',
    _ => throw StateError('unsupported android triple $triple'),
  };
  final ext = Platform.isWindows ? '.cmd' : '';
  final linker =
      '$ndk/toolchains/llvm/prebuilt/$hostTag/bin/$clangPrefix-clang$ext';
  if (!File(linker).existsSync()) {
    throw StateError('NDK clang not found: $linker');
  }
  final envKey =
      'CARGO_TARGET_${triple.toUpperCase().replaceAll('-', '_')}_LINKER';
  env[envKey] = linker;
  env['CC_${triple.replaceAll('-', '_')}'] = linker;
}

String? _findNdkInSdk(Map<String, String> env) {
  final sdk = env['ANDROID_HOME'] ?? env['ANDROID_SDK_ROOT'];
  if (sdk == null) return null;
  final ndkDir = Directory('$sdk/ndk');
  if (!ndkDir.existsSync()) return null;
  final versions = ndkDir
      .listSync()
      .whereType<Directory>()
      .map((d) => d.path)
      .toList()
    ..sort();
  return versions.isEmpty ? null : versions.last;
}

void _configureAppleDeployment(CodeConfig code, Map<String, String> env) {
  if (code.targetOS == OS.iOS) {
    env['IPHONEOS_DEPLOYMENT_TARGET'] =
        code.iOS.deploymentVersion.toString();
  } else if (code.targetOS == OS.macOS) {
    env['MACOSX_DEPLOYMENT_TARGET'] =
        code.macOS.deploymentVersion.toString();
  }
}

String _tail(Object? s) {
  final text = '$s'.trim();
  return text.length <= 600 ? text : text.substring(text.length - 600);
}
