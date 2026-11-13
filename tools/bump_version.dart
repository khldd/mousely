// Sets one version everywhere it appears, so the apps never disagree.
//
//   dart run tools/bump_version.dart 2.1.0
//
// Updates every pubspec.yaml (bumping the build number), the phone's
// lib/src/version.dart and the host's hostVersion constant.
import 'dart:io';

void main(List<String> args) {
  final version = args.isEmpty ? null : args.first;
  if (version == null || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
    stderr.writeln(
      'usage: dart run tools/bump_version.dart <major.minor.patch>',
    );
    exit(64);
  }

  final root = File.fromUri(Platform.script).parent.parent.path;
  String at(String path) => '$root${Platform.pathSeparator}$path';

  for (final pubspec in [
    'protocol/pubspec.yaml',
    'ui_kit/pubspec.yaml',
    'app_android/pubspec.yaml',
    'host_windows/pubspec.yaml',
  ]) {
    final file = File(at(pubspec));
    final text = file.readAsStringSync();
    final match = RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(text);
    if (match == null) continue;
    final build = int.tryParse(
      match.group(1)!.split('+').elementAtOrNull(1) ?? '',
    );
    final next = build == null ? version : '$version+${build + 1}';
    file.writeAsStringSync(
      text.replaceFirst(match.group(0)!, 'version: $next'),
    );
    stdout.writeln('$pubspec -> $next');
  }

  _replace(
    File(at('app_android/lib/src/version.dart')),
    RegExp(r"appVersion = '[^']*'"),
    "appVersion = '$version'",
  );
  _replace(
    File(at('host_windows/lib/src/server.dart')),
    RegExp(r"hostVersion = '[^']*'"),
    "hostVersion = '$version'",
  );
  stdout.writeln('Now update CHANGELOG.md and commit.');
}

void _replace(File file, RegExp pattern, String replacement) {
  final text = file.readAsStringSync();
  if (!pattern.hasMatch(text)) {
    stderr.writeln('Could not find the version in ${file.path}');
    exit(1);
  }
  file.writeAsStringSync(text.replaceFirst(pattern, replacement));
  stdout.writeln('${file.path} -> updated');
}
