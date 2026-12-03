import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trip_cost/app/app.dart';
import 'package:trip_cost/app/locale_controller.dart';
import 'package:trip_cost/core/destinations/country_directory.dart';
import 'package:trip_cost/core/domain/core_models.dart';
import 'package:trip_cost/core/infrastructure/app_providers.dart';
import 'package:trip_cost/core/storage/database/app_database.dart';
import 'package:trip_cost/core/storage/settings/drift_settings_repository.dart';
import 'package:trip_cost/features/startup/presentation/startup_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const ProviderScope(child: TripCostApp(wrapTravel: _wrapProductionTravel)),
  );
}

Widget _wrapProductionTravel(Widget child) => _ProductionTravel(child: child);

Future<AppLanguageMode> _loadInitialLanguageMode(AppDatabase database) async {
  try {
    final settings = await DriftSettingsRepository(database).load();
    return settings?.languageMode ?? AppLanguageMode.system;
  } on Object {
    return AppLanguageMode.system;
  }
}

final class _ProductionTravel extends StatefulWidget {
  const _ProductionTravel({required this.child});

  final Widget child;

  @override
  State<_ProductionTravel> createState() => _ProductionTravelState();
}

final class _ProductionTravelState extends State<_ProductionTravel> {
  late final AppDatabase _database = AppDatabase.open();
  late final Future<ProviderContainer?> _ready = _prepareTravel();
  ProviderContainer? _container;

  Future<ProviderContainer?> _prepareTravel() async {
    final language = await _loadInitialLanguageMode(_database);
    if (!mounted) return null;

    // The travel repositories resolve their overrides from this root container.
    return _container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(_database),
        initialAppLanguageModeProvider.overrideWithValue(language),
        localDataChangeCoordinatorProvider.overrideWith(
          (ref) => ref.watch(productionLocalDataChangeCoordinatorProvider),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _container?.dispose();
    unawaited(_database.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ProviderContainer?>(
    future: _ready,
    builder: (context, snapshot) {
      final container = snapshot.data;
      if (container == null) return const StartupSplashApp();

      return UncontrolledProviderScope(
        container: container,
        child: _TravelSyncBootstrap(child: widget.child),
      );
    },
  );
}

final class _TravelSyncBootstrap extends ConsumerStatefulWidget {
  const _TravelSyncBootstrap({required this.child});

  final Widget child;

  @override
  ConsumerState<_TravelSyncBootstrap> createState() =>
      _TravelSyncBootstrapState();
}

final class _TravelSyncBootstrapState
    extends ConsumerState<_TravelSyncBootstrap> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(Future<void>(CountryDirectory.prewarm));
      if (mounted) {
        unawaited(ref.read(localDataChangeCoordinatorProvider).notify());
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
