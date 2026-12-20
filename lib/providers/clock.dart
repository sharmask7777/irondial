import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Current local time source. UI and date-derived providers read this
/// instead of DateTime.now so tests can pin the clock.
final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);
