import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source contract for the home dashboard cards.
///
/// The per-status summary line (compact labels plus their coloured dots) must
/// never come back under a home card on ANY platform. The widget tests run in
/// the VM, where `kIsWeb` is false, so they can only ever exercise the native
/// layout; this contract is what keeps the Web build honest. It fails in CI the
/// moment the summary rendering, its style, its colour dots or a platform split
/// of the card shell is reintroduced into the card file.
void main() {
  test('home dashboard cards carry no per-status summary or colour dots', () {
    final source = File('lib/live/live_dashboard.dart').readAsStringSync();
    for (final forbidden in const [
      '_cardSummary', // the summary widget itself
      '_cardSummaryStyle', // its label text style
      'BoxShape.circle', // the colour dots it drew
    ]) {
      expect(
        source.contains(forbidden),
        isFalse,
        reason: 'live_dashboard.dart must not contain "$forbidden"',
      );
    }
    // One platform-independent card shell: a Web-only branch would split the
    // layout again, which is exactly what this change removed.
    expect(
      source.contains('kIsWeb'),
      isFalse,
      reason: 'the home card shell must not branch on kIsWeb',
    );
  });
}
