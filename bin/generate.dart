// © 2026 Sebastiano Pallaro
// Released under the terms of MIT license.
// Please see LICENSE for more details.

// dart run miniber:generate <modules> --out <folder>: Dart types written from ASN.1 modules.

import 'dart:io';

import 'package:miniber/miniber.dart';

const _usage = '''
Usage: dart run miniber:generate <module.asn | folder>... --out <folder> [options]

Writes Dart types for the types of the ASN.1 modules: a library, with a part for each module.
A folder stands for its .asn files.

  --out <folder>     where the files are written (required)
  --library <name>   the name of the file of the library (schema_asn1.dart)
  --import <uri>     what the code imports the library from (package:miniber/miniber.dart)
  --int              every INTEGER is an int, whatever its range
  --no-format        the files are left as they are written, not formatted with "dart format"
''';

Never _fail(String message) {
  stderr.writeln(message);
  exit(2);
}

/// The text of a file of modules, which is UTF-8.
String _read(File file) {
  try {
    return file.readAsStringSync();
  } on FileSystemException catch (error) {
    final reason = error.osError?.message.trim();
    stderr.writeln(reason == null || reason.isEmpty
        ? '${file.path}: the file is not UTF-8 text.'
        : "${file.path}: the file can't be read ($reason).");
    exit(1);
  }
}

/// What the command line asks for.
class _Arguments {
  final inputs = <String>[];
  String? out;
  var library = 'schema_asn1.dart';
  var import = 'package:miniber/miniber.dart';
  var allInt = false;
  var format = true;

  /// Reads the arguments; false when they ask for the help alone, which is written.
  bool parse(List<String> arguments) {
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      switch (argument) {
        case '--help' || '-h':
          stdout.write(_usage);
          return false;
        case '--out':
          out = _valueOf(arguments, ++i);
        case '--library':
          library = _valueOf(arguments, ++i);
        case '--import':
          import = _valueOf(arguments, ++i);
        case '--int':
          allInt = true;
        case '--no-format':
          format = false;
        default:
          if (argument.startsWith('-')) {
            _fail('Unknown option $argument.\n\n$_usage');
          }
          inputs.add(argument);
      }
    }
    return true;
  }
}

/// The value of an option, which is the argument at [index], after the option.
String _valueOf(List<String> arguments, int index) {
  if (index >= arguments.length) {
    _fail('${arguments[index - 1]} needs a value.\n\n$_usage');
  }
  return arguments[index];
}

/// The texts of the files given, and of the .asn files of the folders given.
List<String> _readInputs(List<String> inputs) {
  final texts = <String>[];
  for (final input in inputs) {
    final folder = Directory(input);
    if (folder.existsSync()) {
      texts.addAll(_asnFilesOf(folder, input).map(_read));
    } else if (File(input).existsSync()) {
      texts.add(_read(File(input)));
    } else {
      _fail('$input: no such file or folder.');
    }
  }
  return texts;
}

/// The .asn files of a folder, by name: there must be one at least.
List<File> _asnFilesOf(Directory folder, String input) {
  final files = folder
      .listSync()
      .whereType<File>()
      .where((f) => f.path.toLowerCase().endsWith('.asn'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) {
    _fail('$input: no .asn files.');
  }
  return files;
}

/// Writes the files of the code in the folder, and gives their paths.
List<String> _writeFiles(GeneratedCode code, String out) {
  final target = Directory(out)..createSync(recursive: true);
  final paths = <String>[];
  for (final file in code.files) {
    final path = '${target.path}${Platform.pathSeparator}${file.name}';
    File(path).writeAsStringSync(file.text);
    paths.add(path);
    stdout.writeln(path);
  }
  return paths;
}

void main(List<String> arguments) {
  final given = _Arguments();
  if (!given.parse(arguments)) {
    return;
  }
  final out = given.out;
  final library = given.library;
  if (given.inputs.isEmpty || out == null) {
    _fail(_usage);
  }
  if (!library.endsWith('.dart') || library.contains('/') || library.contains(r'\')) {
    _fail('--library takes the name of a .dart file, without a folder.');
  }

  final texts = _readInputs(given.inputs);

  final GeneratedCode code;
  try {
    code = generateDart(texts,
        options: GenerateOptions(allInt: given.allInt, library: library, import: given.import));
  } on Asn1SchemaException catch (error) {
    stderr.writeln(error.message);
    exit(1);
  }
  for (final warning in code.warnings) {
    stderr.writeln('warning: $warning');
  }
  final paths = _writeFiles(code, out);
  if (given.format) {
    final result = Process.runSync(Platform.resolvedExecutable, ['format', ...paths]);
    if (result.exitCode != 0) {
      stderr.writeln('The files are written, but "dart format" failed:\n${result.stderr}');
      exit(1);
    }
  }
}
