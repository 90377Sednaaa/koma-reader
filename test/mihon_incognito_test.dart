import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('MihonExtensionService Incognito Mode', () {
    test('defaults to false for global incognito and empty for extension incognito', () {
      final service = MihonExtensionService();
      expect(service.globalIncognito, isFalse);
      expect(service.incognitoExtensions, isEmpty);
      expect(service.isIncognitoActive(), isFalse);
      expect(service.isIncognitoActive(pkg: 'com.example.manga'), isFalse);
    });

    test('toggling global incognito updates state and notifies listeners', () async {
      final service = MihonExtensionService();
      var notifications = 0;
      service.addListener(() => notifications++);

      await service.setGlobalIncognito(true);
      expect(service.globalIncognito, isTrue);
      expect(service.isIncognitoActive(), isTrue);
      expect(service.isIncognitoActive(pkg: 'com.any.pkg'), isTrue);
      expect(service.isIncognitoActive(sourceId: '12345'), isTrue);
      expect(notifications, equals(1));

      await service.setGlobalIncognito(false);
      expect(service.globalIncognito, isFalse);
      expect(service.isIncognitoActive(), isFalse);
      expect(notifications, equals(2));
    });

    test('per-extension incognito works independently', () async {
      final service = MihonExtensionService();
      const pkg = 'eu.kanade.tachiyomi.extension.en.comicfury';

      expect(service.isExtensionIncognito(pkg), isFalse);
      expect(service.isIncognitoActive(pkg: pkg), isFalse);

      await service.setExtensionIncognito(pkg, true);
      expect(service.isExtensionIncognito(pkg), isTrue);
      expect(service.isIncognitoActive(pkg: pkg), isTrue);
      expect(service.isIncognitoActive(pkg: 'other.pkg'), isFalse);

      await service.setExtensionIncognito(pkg, false);
      expect(service.isExtensionIncognito(pkg), isFalse);
      expect(service.isIncognitoActive(pkg: pkg), isFalse);
    });

    test('restores incognito preferences from SharedPreferences on initialize', () async {
      SharedPreferences.setMockInitialValues({
        'koma_global_incognito': true,
        'koma_incognito_extensions': ['eu.kanade.tachiyomi.extension.en.asmhentai'],
      });

      final service = MihonExtensionService();
      await service.initialize();

      expect(service.globalIncognito, isTrue);
      expect(
        service.isExtensionIncognito('eu.kanade.tachiyomi.extension.en.asmhentai'),
        isTrue,
      );
    });
  });
}
