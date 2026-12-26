import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'core/theme.dart';
import 'data/store.dart';
import 'features/shell.dart';
import 'sources/catalogue.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Mona Sans'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(await buildApp((await getApplicationSupportDirectory()).path));
}

Future<Widget> buildApp(String folder) async {
  await Directory(folder).create(recursive: true);
  final (library, sources) =
      await (JsonFile('$folder/library.json').read(), JsonFile('$folder/sources.json').read()).wait;
  return ProviderScope(
    overrides: [
      dataFolderProvider.overrideWithValue(folder),
      initialLibraryProvider.overrideWithValue(libraryFromJson(library)),
      initialSourcesProvider.overrideWithValue(sourcesFromJson(sources)),
    ],
    child: const PulseApp(),
  );
}

class PulseApp extends StatelessWidget {
  const PulseApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Vestra',
        debugShowCheckedModeBanner: false,
        theme: pulseTheme(Brightness.light),
        darkTheme: pulseTheme(Brightness.dark),
        home: const Shell(),
      );
}
