/// Shared wire protocol for Mousely.
///
/// Both the Windows host and the Android app depend on this package, so a
/// change to a message shape is a compile error on whichever side forgets to
/// keep up rather than a silent runtime mismatch.
library;

export 'src/codec.dart';
export 'src/discovery.dart';
export 'src/enums.dart';
export 'src/messages.dart';
export 'src/pairing.dart';
