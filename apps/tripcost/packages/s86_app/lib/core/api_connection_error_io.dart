import 'dart:io';

bool isIoConnectionError(Object error) =>
    error is TlsException || error is SocketException || error is HttpException;
