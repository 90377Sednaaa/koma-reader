import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('roundtrips the token through the injected seams', () async {
    final backing = <String, String>{};
    final store = TrackerTokenStore(
      read: (key) async => backing[key],
      write: (key, value) async {
        if (value == null) {
          backing.remove(key);
        } else {
          backing[key] = value;
        }
      },
      delete: (key) async => backing.remove(key),
    );

    expect(await store.readAniListToken(), isNull);
    await store.writeAniListToken('secret-token');
    expect(await store.readAniListToken(), 'secret-token');
    await store.deleteAniListToken();
    expect(await store.readAniListToken(), isNull);
  });
}
