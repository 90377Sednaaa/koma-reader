import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/services/open_source_licenses_service.dart';

void main() {
  group('OpenSourceLicensesService.detectLicenseName', () {
    test('identifies common open-source licenses', () {
      expect(
        OpenSourceLicensesService.detectLicenseName(
          'Apache License\nVersion 2.0, January 2004',
        ),
        'Apache License 2.0',
      );
      expect(
        OpenSourceLicensesService.detectLicenseName(
          'The MIT License (MIT)\nPermission is hereby granted, free of charge',
        ),
        'MIT License',
      );
      expect(
        OpenSourceLicensesService.detectLicenseName(
          'Redistribution and use in source and binary forms...\n'
          '3. Neither the name of the copyright holder nor the names...',
        ),
        'BSD 3-Clause License',
      );
      expect(
        OpenSourceLicensesService.detectLicenseName(
          'SIL OPEN FONT LICENSE Version 1.1',
        ),
        'SIL Open Font License 1.1',
      );
    });
  });

  group('OpenSourceLicensesService.loadAll', () {
    test('merges Dart LicenseRegistry entries with native acknowledgements',
        () async {
      final stream = Stream<LicenseEntry>.fromIterable([
        const LicenseEntryWithLineBreaks(
          ['dio'],
          'MIT License\n\nCopyright (c) 2024 cfug.dev\n\nPermission is hereby granted, free of charge...',
        ),
        const LicenseEntryWithLineBreaks(
          ['custom_pkg'],
          'Copyright 2025 Acme Maintainers\nRedistribution and use in source and binary forms, with or without modification.',
        ),
      ]);

      final items = await OpenSourceLicensesService.loadAll(
        licenseStream: stream,
        loadAsset: (_) async => 'SIL OPEN FONT LICENSE Version 1.1\nPoppins',
      );

      final names = items.map((e) => e.name).toList();
      expect(names, containsAll(['dio', 'custom_pkg', 'OkHttp & OkHttp Brotli', 'Jsoup', 'Poppins Font Family']));

      final dio = items.firstWhere((e) => e.name == 'dio');
      expect(dio.licenseName, 'MIT License');
      expect(dio.version, '5.11.1');
      expect(dio.author, 'cfug.dev');

      final poppins = items.firstWhere((e) => e.name == 'Poppins Font Family');
      expect(poppins.licenseName, 'SIL Open Font License 1.1');
      expect(poppins.licenseText, contains('Poppins'));

      // Sorted alphabetically
      final sorted = [...names]
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      expect(names, sorted);
    });
  });
}
