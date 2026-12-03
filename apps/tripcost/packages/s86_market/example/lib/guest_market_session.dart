import 'package:s86_market/s86_host.dart';
import 'package:s86_market/s86_market.dart';

import 'account_session.dart';

Future<GuestMarketController> createGuestMarketSession() =>
    createConfiguredGuestMarketSession(
      baseUri: Uri.parse(s86GuestApiEndpoint),
      packageName: s86GuestPackageName,
    );
