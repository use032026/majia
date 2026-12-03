import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:s86_market/s86_market.dart';
import 'package:trip_cost/app/app.dart';
import 'package:trip_cost/app/locale_controller.dart';
import 'package:trip_cost/app/router/app_router.dart';
import 'package:trip_cost/app/router/app_routes.dart';
import 'package:trip_cost/app/shell/app_shell.dart';
import 'package:trip_cost/core/domain/core_models.dart';
import 'package:trip_cost/core/infrastructure/app_providers.dart';
import 'package:trip_cost/features/converter/presentation/home_page.dart';
import 'package:trip_cost/features/onboarding/presentation/onboarding_page.dart';
import 'package:trip_cost/features/startup/application/startup_controller.dart';
import 'package:trip_cost/features/startup/data/startup_side_client.dart';
import 'package:trip_cost/features/startup/data/startup_state_store.dart';
import 'package:trip_cost/features/startup/presentation/startup_page.dart';
import 'package:trip_cost/features/trip/presentation/trips_page.dart';

import 'helpers/isolated_test_database.dart';
import 'helpers/m4_fakes.dart';

const _s86Home = Key('s86-host-home');
const _offlineMarket = Key('s86-offline-market');

void main() {
  testWidgets('startup waits for the side before showing either home', (
    tester,
  ) async {
    final response = Completer<StartupSide>();

    await tester.pumpWidget(_app(() => response.future));
    await tester.pump();

    expect(find.byType(LaunchMark), findsOneWidget);
    expect(find.byKey(_s86Home), findsNothing);
    expect(find.byType(AppShell), findsNothing);
    expect(find.byType(OnboardingPage), findsNothing);

    response.complete(StartupSide.travel);
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('A opens S86 before first-run travel setup', (tester) async {
    final store = _MemoryStartupStore(complete: false);
    var checkCount = 0;

    await tester.pumpWidget(
      _app(() async {
        checkCount++;
        return StartupSide.s86;
      }, store: store),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(_s86Home), findsOneWidget);
    expect(find.byType(AppShell), findsNothing);
    expect(find.byType(OnboardingPage), findsNothing);
    expect(store.complete, isFalse);
    _expectNoModeSwitch();

    await tester.tap(find.byKey(_offlineMarket));
    await tester.pumpAndSettle();
    expect(find.byType(MarketScreen), findsOneWidget);
    _expectNoModeSwitch();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MarketScreen), findsNothing);
    expect(find.byKey(_s86Home), findsOneWidget);

    await _go(tester, AppRoutes.trips);
    expect(find.byType(TripsPage), findsNothing);
    expect(find.byKey(_s86Home), findsOneWidget);
    expect(checkCount, 1);
  });

  testWidgets('B opens travel and rejects a direct S86 route', (tester) async {
    await tester.pumpWidget(_app(() async => StartupSide.travel));
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byKey(_s86Home), findsNothing);
    _expectNoModeSwitch();

    await _go(tester, AppRoutes.s86);
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byKey(_s86Home), findsNothing);
  });

  testWidgets('B keeps the first-run travel onboarding', (tester) async {
    final store = _MemoryStartupStore(complete: false);

    await tester.pumpWidget(_app(() async => StartupSide.travel, store: store));
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.byKey(_s86Home), findsNothing);
    _expectNoModeSwitch();

    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();

    expect(store.complete, isTrue);
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('a failed side check falls back to the travel home', (
    tester,
  ) async {
    await tester.pumpWidget(_app(() async => throw StateError('offline')));
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(LaunchMark), findsNothing);
    expect(find.byKey(_s86Home), findsNothing);
    _expectNoModeSwitch();
  });
}

Widget _app(
  Future<StartupSide> Function() checkSide, {
  StartupStateStore? store,
}) {
  final database = createIsolatedTestDatabase();
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      initialAppLanguageModeProvider.overrideWithValue(AppLanguageMode.english),
      startupSideCheckProvider.overrideWithValue(checkSide),
      startupStateStoreProvider.overrideWithValue(
        store ?? _MemoryStartupStore(),
      ),
      rateRepositoryProvider.overrideWithValue(createFakeRateRepository()),
      settingsRepositoryProvider.overrideWithValue(MemorySettingsRepository()),
      tripRepositoryProvider.overrideWithValue(MemoryTripRepository()),
      expenseRepositoryProvider.overrideWithValue(MemoryExpenseRepository()),
      paymentMethodRepositoryProvider.overrideWithValue(
        MemoryPaymentMethodRepository(),
      ),
      feeCalibrationRepositoryProvider.overrideWithValue(
        MemoryFeeCalibrationRepository(),
      ),
      networkStatusProvider.overrideWithValue(
        const FakeNetworkStatusProvider(),
      ),
    ],
    child: const TripCostApp(),
  );
}

Future<void> _go(WidgetTester tester, String location) async {
  final context = tester.element(find.byType(TripCostApp));
  final container = ProviderScope.containerOf(context, listen: false);
  container.read(appRouterProvider).go(location);
  await tester.pumpAndSettle();
}

void _expectNoModeSwitch() {
  expect(find.byKey(const Key('app-mode-travel')), findsNothing);
  expect(find.byKey(const Key('app-mode-s86')), findsNothing);
}

final class _MemoryStartupStore implements StartupStateStore {
  _MemoryStartupStore({this.complete = true});

  bool complete;

  @override
  Future<bool> isOnboardingComplete() async => complete;

  @override
  Future<void> markOnboardingComplete() async {
    complete = true;
  }

  @override
  Future<void> resetOnboarding() async {
    complete = false;
  }
}
