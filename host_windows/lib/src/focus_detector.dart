import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Works out whether the thing that just took focus is something you can type
/// into, so the phone can raise its keyboard on its own.
///
/// Two signals are combined, because neither covers the whole desktop:
///
/// * **The Win32 caret** is what classic desktop applications expose — Notepad,
///   rename boxes, dialog fields. It costs about a millisecond to read.
/// * **UI Automation** reports the focused element's control type, and is the
///   only signal that works for Chrome, Electron and anything else that draws
///   its own text fields rather than using a native `EDIT` control.
///
/// UI Automation is a cross-process call, and a process that does not answer —
/// a fullscreen game, an application that has hung — makes it sit until COM
/// times out. Measured on a machine with a fullscreen game focused, that was
/// **2.6 seconds a call**. Run inline that would freeze the whole host after
/// every single click, stalling cursor movement and scrolling along with it.
///
/// So the expensive half runs in its own isolate, and the caller gives up long
/// before COM does. The worst case is that the keyboard does not appear by
/// itself and the user taps the keyboard button, which is exactly where they
/// were before this feature existed.
class FocusDetector {
  FocusDetector._(this._worker, this._fromWorker);

  final SendPort _worker;
  final Stream<dynamic> _fromWorker;

  /// True while the worker is inside a UI Automation call that has not come
  /// back. Piling more requests behind a stuck one would only queue up answers
  /// nobody is waiting for any more.
  bool _busy = false;

  bool _disposed = false;

  /// How long to wait for UI Automation before assuming the focused window is
  /// not going to answer. Comfortably longer than a healthy query, far shorter
  /// than COM's own timeout.
  static const _budget = Duration(milliseconds: 220);

  static Future<FocusDetector> create() async {
    final receive = ReceivePort();
    await Isolate.spawn(_workerMain, receive.sendPort, debugName: 'mousely-uia');

    final stream = receive.asBroadcastStream();
    final worker = await stream.first as SendPort;
    return FocusDetector._(worker, stream);
  }

  /// True when the focused element looks like a text entry point.
  Future<bool> isTextInputFocused() async {
    if (_disposed) return false;

    // Fast path: a blinking caret is proof enough, costs about a millisecond,
    // and needs no cross-process call at all. Native applications never reach
    // the expensive half.
    if (hasBlinkingCaret()) return true;

    // Slow path, for applications that draw their own text fields.
    if (_busy) return false;
    _busy = true;

    // Subscribe before asking, so a fast reply cannot arrive unheard.
    final reply = _fromWorker.first;

    // Release the latch when the worker finally answers, even if we stopped
    // waiting long ago. Asking again while a call is still outstanding would
    // pair the next request with the previous reply and desynchronise the two
    // from then on.
    unawaited(
      reply.catchError((Object _) => false).whenComplete(() => _busy = false),
    );

    _worker.send(null);

    try {
      return await reply.timeout(_budget) == true;
    } on TimeoutException {
      // The focused window is not answering. Leave the keyboard alone.
      return false;
    } on Object {
      return false;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _worker.send('quit');
  }
}

/// Reads the foreground thread's caret. Cheap, and safe to call inline.
bool hasBlinkingCaret() => using((arena) {
      final foreground = GetForegroundWindow();
      if (foreground.address == 0) return false;

      final threadId = GetWindowThreadProcessId(foreground, nullptr);
      if (threadId == 0) return false;

      final info = arena<GUITHREADINFO>();
      info.ref.cbSize = sizeOf<GUITHREADINFO>();

      if (!GetGUIThreadInfo(threadId, info).value) return false;

      // A menu is open, or the window is being dragged or resized. Focus is
      // parked wherever it was, so whatever the caret says is stale.
      final flags = info.ref.flags;
      if (flags.has(GUI_INMENUMODE) ||
          flags.has(GUI_POPUPMENUMODE) ||
          flags.has(GUI_SYSTEMMENUMODE) ||
          flags.has(GUI_INMOVESIZE)) {
        return false;
      }

      if (info.ref.hwndCaret.address == 0) return false;

      // Existing is not the same as showing. Applications create their caret
      // when the window activates and destroy it when it deactivates, so it
      // outlives the field that owns it: click Notepad's text and then its
      // toolbar, and `hwndCaret` still points at the editor. Only the blink
      // flag tracks whether the caret is on screen right now, which is the
      // question actually being asked.
      return flags.has(GUI_CARETBLINKING);
    });

// ---------------------------------------------------------------------------
// Worker isolate
// ---------------------------------------------------------------------------

const _clsidCUIAutomation = '{FF48DBA4-60EF-4201-AA87-54103EEF594E}';

/// Owns the UI Automation client and answers one question: does the focused
/// element accept text? It lives in its own isolate so that a call which never
/// returns costs nothing but this thread.
void _workerMain(SendPort toMain) {
  final commands = ReceivePort();
  toMain.send(commands.sendPort);

  // COM has thread affinity, so the client belongs to this isolate alone and
  // cannot be handed across from the main one.
  IUIAutomation? automation;
  try {
    CoInitializeEx(COINIT_MULTITHREADED);
    automation = using((arena) {
      final clsid = arena<GUID>()..ref.setGUID(_clsidCUIAutomation);
      return CoCreateInstance<IUIAutomation>(clsid, null, CLSCTX_ALL);
    });
  } on Object {
    automation = null;
  }

  commands.listen((dynamic message) {
    if (message == 'quit') {
      automation?.release();
      commands.close();
      return;
    }
    toMain.send(_focusedElementAcceptsText(automation));
  });
}

bool _focusedElementAcceptsText(IUIAutomation? automation) {
  if (automation == null) return false;

  try {
    final element = automation.getFocusedElement();
    if (element == null) return false;

    final controlType = element.currentControlType;
    element.release();

    // An <input> or <textarea> in a browser maps to Edit, as do most
    // custom-drawn text boxes.
    if (controlType == UIA_EditControlTypeId) return true;

    // Document covers rich text and code editors — but also an entire web
    // page, so clicking ordinary prose lands here too. Since the caret check
    // already ran and said no, treating Document as typable would pop the
    // keyboard on every click in a browser. Not worth it.
    return false;
  } on Object {
    // Focus can move out from under the call, which throws rather than
    // returning a failure code.
    return false;
  }
}
