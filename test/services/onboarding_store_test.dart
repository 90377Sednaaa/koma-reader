import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/onboarding_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('OnboardingStore', () {
    test('brand-new install needs onboarding', () async {
      SharedPreferences.setMockInitialValues({});
      final store = OnboardingStore();
      await store.load(hasExistingUserData: () async => false);

      expect(store.isLoaded, isTrue);
      expect(store.completed, isFalse);
      expect(store.needsOnboarding, isTrue);
    });

    test('existing install marker in SharedPreferences auto-completes onboarding',
        () async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      final store = OnboardingStore();
      await store.load(hasExistingUserData: () async => false);

      expect(store.completed, isTrue);
      expect(store.needsOnboarding, isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(OnboardingStore.storageKey), isTrue);
    });

    test('hasExistingUserData probe auto-completes onboarding for upgraders',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = OnboardingStore();
      await store.load(hasExistingUserData: () async => true);

      expect(store.completed, isTrue);
      expect(store.needsOnboarding, isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(OnboardingStore.storageKey), isTrue);
    });

    test('markCompleted persists across reloads', () async {
      SharedPreferences.setMockInitialValues({});
      final store = OnboardingStore();
      await store.load(hasExistingUserData: () async => false);
      expect(store.needsOnboarding, isTrue);

      await store.markCompleted();
      expect(store.completed, isTrue);
      expect(store.needsOnboarding, isFalse);

      final reloaded = OnboardingStore();
      await reloaded.load(hasExistingUserData: () async => false);
      expect(reloaded.completed, isTrue);
      expect(reloaded.needsOnboarding, isFalse);
    });
  });
}
