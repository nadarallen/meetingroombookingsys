import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/coverage_gate.dart' as gate;

void main() {
  group('coverage_gate', () {
    test('include prefixes filter files and exclude substrings drop matches',
        () {
      const lcov = '''
SF:lib/core/utils/validators.dart
DA:1,1
DA:2,1
end_of_record
SF:lib/core/utils/generated.g.dart
DA:1,0
DA:2,0
end_of_record
SF:lib/features/other/foo.dart
DA:1,0
DA:2,0
end_of_record
''';

      final stats = gate.evaluateLcovContent(
        lcov,
        includes: const ['lib/core/utils'],
        excludes: const ['.g.dart'],
      );

      expect(stats.totalLines, 2);
      expect(stats.hitLines, 2);
      expect(stats.percentage, 100.0);
    });

    test('min below exits 1 and meeting min exits 0', () async {
      final tempDir = await Directory.systemTemp.createTemp('cov_gate_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final lcovFile = File('${tempDir.path}/lcov.info');
      await lcovFile.writeAsString('''
SF:lib/core/utils/validators.dart
DA:1,1
DA:2,0
end_of_record
''');

      final outFail = StringBuffer();
      final errFail = StringBuffer();
      final failCode = gate.runCoverageGate(
        [lcovFile.path, '--min', '70', '--include', 'lib/core/utils'],
        out: outFail,
        err: errFail,
      );
      expect(failCode, 1);
      expect(outFail.toString().trim(),
          'coverage(lib/core/utils): 50.0% (min 70)');
      expect(errFail.toString(), isEmpty);

      final outPass = StringBuffer();
      final passCode = gate.runCoverageGate(
        [lcovFile.path, '--min', '50', '--include', 'lib/core/utils'],
        out: outPass,
        err: errFail,
      );
      expect(passCode, 0);
      expect(outPass.toString().trim(),
          'coverage(lib/core/utils): 50.0% (min 50)');
    });

    test('zero lines yields 0 percent and exits 1 when min > 0', () async {
      final tempDir = await Directory.systemTemp.createTemp('cov_gate_zero_');
      addTearDown(() => tempDir.delete(recursive: true));
      final lcovFile = File('${tempDir.path}/lcov.info');
      await lcovFile.writeAsString('');

      final stats = gate.evaluateLcovContent('');
      expect(stats.totalLines, 0);
      expect(stats.hitLines, 0);
      expect(stats.percentage, 0.0);

      final out = StringBuffer();
      final code = gate.runCoverageGate(
        [lcovFile.path, '--min', '30'],
        out: out,
      );
      expect(code, 1);
      expect(out.toString().trim(), 'coverage(all): 0.0% (min 30)');
    });

    test('missing file or invalid args exits 2', () {
      final err = StringBuffer();
      expect(
        gate.runCoverageGate(['nonexistent.info', '--min', '30'], err: err),
        2,
      );
      expect(
        gate.runCoverageGate(['--min', '30'], err: err),
        2,
      );
    });
  });
}
