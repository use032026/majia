import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trip_cost/features/startup/data/startup_side_client.dart';
import 'package:trip_cost/features/startup/data/startup_state_store.dart';

enum StartupDestination { onboarding, home, s86 }

final startupStateStoreProvider = Provider<StartupStateStore>((ref) {
  return SharedPreferencesStartupStateStore();
});

final startupSideCheckProvider = Provider<Future<StartupSide> Function()>(
  (ref) => () async {
    if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
      return checkInstalledStartupSide();
    }
    return StartupSide.travel;
  },
);

final startupSideProvider = FutureProvider<StartupSide>((ref) async {
  try {
    return await ref.read(startupSideCheckProvider)();
  } on Object {
    return StartupSide.travel;
  }
});

final startupDestinationProvider = FutureProvider<StartupDestination>((
  ref,
) async {
  if (await ref.watch(startupSideProvider.future) == StartupSide.s86) {
    return StartupDestination.s86;
  }
  return readTravelStartupDestination(ref.read(startupStateStoreProvider));
});

Future<StartupDestination> readTravelStartupDestination(
  StartupStateStore store,
) async {
  try {
    final isComplete = await store.isOnboardingComplete();
    return isComplete ? StartupDestination.home : StartupDestination.onboarding;
  } on Object {
    // Local preference failures must never leave the app on the launch frame.
    return StartupDestination.onboarding;
  }
}
