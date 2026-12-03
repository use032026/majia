import 'remembered_login.dart';

RememberedLoginStorage createRememberedLoginStorage(String namespace) =>
    PlatformRememberedLoginStorage(namespace);
