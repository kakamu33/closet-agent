import 'package:web/web.dart' as web;

/// Small synchronous metadata only. Image bytes are stored in IndexedDB.
class BrowserStorage {
  const BrowserStorage();
  String? operator [](String key) => web.window.localStorage.getItem(key);
  void operator []=(String key, String value) =>
      web.window.localStorage.setItem(key, value);
  void remove(String key) => web.window.localStorage.removeItem(key);
  bool containsKey(String key) => this[key] != null;
}

const browserStorage = BrowserStorage();
