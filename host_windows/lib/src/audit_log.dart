import 'dart:async';
import 'dart:io';

/// One line of the host's activity record.
class AuditEntry {
  AuditEntry(this.at, this.event, this.detail, {this.warning = false});

  final DateTime at;
  final String event;
  final String detail;

  /// True for things worth a second look: refused connections, wrong codes.
  final bool warning;

  @override
  String toString() =>
      '${at.toIso8601String()} ${warning ? 'WARN' : 'INFO'} $event'
      '${detail.isEmpty ? '' : ' $detail'}';
}

/// A small local record of who connected, who was refused and why.
///
/// It exists so that "did something try to get in?" has an answer. It records
/// connection events only — never pointer movement, key presses or typed text.
class AuditLog {
  AuditLog._(this._file);

  /// Keeps entries in memory only. Used by tests.
  AuditLog.memory() : _file = null;

  /// Writes to `mousely.log` inside [directory], keeping one older file.
  factory AuditLog.inDirectory(Directory directory) => AuditLog._(
        File('${directory.path}${Platform.pathSeparator}mousely.log'),
      );

  final File? _file;

  static const _maxInMemory = 300;
  static const _maxFileBytes = 256 * 1024;

  final List<AuditEntry> _entries = [];

  /// Most recent first.
  List<AuditEntry> get entries => _entries.reversed.toList();

  /// Called after each new entry so a visible log view can refresh.
  void Function()? onChanged;

  Future<void> _queue = Future.value();

  void info(String event, [String detail = '']) => _add(event, detail, false);

  void warn(String event, [String detail = '']) => _add(event, detail, true);

  void _add(String event, String detail, bool warning) {
    // Entries name devices and addresses supplied by the other side; keep
    // them to one printable line so nothing can forge extra log lines.
    final entry = AuditEntry(
      DateTime.now(),
      event,
      detail.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' '),
      warning: warning,
    );
    _entries.add(entry);
    if (_entries.length > _maxInMemory) _entries.removeAt(0);
    onChanged?.call();

    final file = _file;
    if (file == null) return;
    _queue = _queue.then((_) async {
      try {
        await file.parent.create(recursive: true);
        if (await file.exists() && await file.length() > _maxFileBytes) {
          final old = File('${file.path}.1');
          if (await old.exists()) await old.delete();
          await file.rename(old.path);
        }
        await file.writeAsString('$entry\r\n', mode: FileMode.append);
      } on Object {
        // A log that cannot be written must never take the host down.
      }
    });
  }

  /// Completes once everything queued so far has reached the disk.
  Future<void> flush() => _queue;
}
