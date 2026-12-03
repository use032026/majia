String? pwaInstallPlatform() => null;

bool pwaInstallDismissed(String packageName, String platform) => false;

void dismissPwaInstall(String packageName, String platform) {}

void setPwaInstallIdentity(String brand) {}

Future<void> registerPwaWorker() async {}

Future<void> reinstallCurrentPwa() async {}
