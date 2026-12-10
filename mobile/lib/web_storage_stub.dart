// Fuori dal web non si usa: vedi storage.dart.
String? webRead(String key) => throw UnsupportedError('solo web');
void webWrite(String key, String value) => throw UnsupportedError('solo web');
void webDelete(String key) => throw UnsupportedError('solo web');
