import 'dart:io';

class CoverageStats {
  const CoverageStats({
    required this.hitLines,
    required this.totalLines,
  });

  final int hitLines;
  final int totalLines;

  double get percentage =>
      totalLines == 0 ? 0.0 : (hitLines / totalLines) * 100.0;
}

class ParsedCoverageArgs {
  const ParsedCoverageArgs({
    required this.lcovPath,
    required this.minPercent,
    required this.includes,
    required this.excludes,
  });

  final String lcovPath;
  final double minPercent;
  final List<String> includes;
  final List<String> excludes;
}

ParsedCoverageArgs? parseCoverageArgs(
  List<String> args, {
  void Function(String)? onError,
}) {
  String? lcovPath;
  double? minPercent;
  final includes = <String>[];
  final excludes = <String>[];

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--min') {
      if (i + 1 >= args.length) {
        onError?.call('Missing value for --min.');
        return null;
      }
      minPercent = double.tryParse(args[++i]);
      if (minPercent == null || minPercent < 0 || minPercent > 100) {
        onError?.call('Invalid --min percentage: ${args[i]}');
        return null;
      }
    } else if (arg == '--include') {
      if (i + 1 >= args.length) {
        onError?.call('Missing value for --include.');
        return null;
      }
      includes.add(_normalizePath(args[++i]));
    } else if (arg == '--exclude') {
      if (i + 1 >= args.length) {
        onError?.call('Missing value for --exclude.');
        return null;
      }
      excludes.add(_normalizePath(args[++i]));
    } else if (arg.startsWith('-')) {
      onError?.call('Unknown option: $arg');
      return null;
    } else if (lcovPath == null) {
      lcovPath = arg;
    } else {
      onError?.call('Unexpected positional argument: $arg');
      return null;
    }
  }

  if (lcovPath == null || minPercent == null) {
    onError?.call(
      'Usage: dart run tool/coverage_gate.dart <lcov> --min <pct> '
      '[--include <prefix>]... [--exclude <substr>]...',
    );
    return null;
  }

  return ParsedCoverageArgs(
    lcovPath: lcovPath,
    minPercent: minPercent,
    includes: includes,
    excludes: excludes,
  );
}

CoverageStats evaluateLcovContent(
  String content, {
  List<String> includes = const [],
  List<String> excludes = const [],
}) {
  var totalLines = 0;
  var hitLines = 0;

  String? currentFile;
  var fileDaTotal = 0;
  var fileDaHit = 0;
  int? fileLf;
  int? fileLh;

  void flushRecord() {
    final file = currentFile;
    if (file == null) return;
    if (_matchesScope(file, includes: includes, excludes: excludes)) {
      if (fileDaTotal > 0) {
        totalLines += fileDaTotal;
        hitLines += fileDaHit;
      } else if (fileLf != null) {
        totalLines += fileLf!;
        hitLines += fileLh ?? 0;
      }
    }
    currentFile = null;
    fileDaTotal = 0;
    fileDaHit = 0;
    fileLf = null;
    fileLh = null;
  }

  for (final rawLine in content.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;

    if (line.startsWith('SF:')) {
      flushRecord();
      currentFile = _normalizePath(line.substring(3));
    } else if (line.startsWith('DA:')) {
      final parts = line.substring(3).split(',');
      if (parts.length >= 2) {
        final hits = int.tryParse(parts[1]) ?? 0;
        fileDaTotal += 1;
        if (hits > 0) {
          fileDaHit += 1;
        }
      }
    } else if (line.startsWith('LF:')) {
      fileLf = int.tryParse(line.substring(3));
    } else if (line.startsWith('LH:')) {
      fileLh = int.tryParse(line.substring(3));
    } else if (line == 'end_of_record') {
      flushRecord();
    }
  }
  flushRecord();

  return CoverageStats(hitLines: hitLines, totalLines: totalLines);
}

int runCoverageGate(
  List<String> args, {
  StringSink? out,
  StringSink? err,
}) {
  final outSink = out ?? stdout;
  final errSink = err ?? stderr;

  final parsed = parseCoverageArgs(
    args,
    onError: (msg) => errSink.writeln(msg),
  );
  if (parsed == null) {
    return 2;
  }

  final file = File(parsed.lcovPath);
  if (!file.existsSync()) {
    errSink.writeln('LCOV file not found: ${parsed.lcovPath}');
    return 2;
  }

  final content = file.readAsStringSync();
  final stats = evaluateLcovContent(
    content,
    includes: parsed.includes,
    excludes: parsed.excludes,
  );

  final scope = parsed.includes.isEmpty ? 'all' : parsed.includes.join(',');
  final pctText = stats.percentage.toStringAsFixed(1);
  final minText = parsed.minPercent == parsed.minPercent.roundToDouble()
      ? parsed.minPercent.toInt().toString()
      : parsed.minPercent.toString();

  outSink.writeln('coverage($scope): $pctText% (min $minText)');
  return stats.percentage >= parsed.minPercent ? 0 : 1;
}

String _normalizePath(String path) => path.replaceAll('\\', '/');

bool _matchesScope(
  String filePath, {
  required List<String> includes,
  required List<String> excludes,
}) {
  for (final substr in excludes) {
    if (filePath.contains(substr)) {
      return false;
    }
  }
  if (includes.isEmpty) {
    return true;
  }
  for (final prefix in includes) {
    if (filePath.startsWith(prefix)) {
      return true;
    }
  }
  return false;
}

void main(List<String> args) {
  exitCode = runCoverageGate(args);
}
