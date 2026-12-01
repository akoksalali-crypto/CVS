import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'providers/cms_providers.dart';
import 'screens/main_cms_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  runApp(
    const ProviderScope(
      child: CmsCameraViewerApp(),
    ),
  );
}

class CmsCameraViewerApp extends ConsumerStatefulWidget {
  const CmsCameraViewerApp({super.key});

  @override
  ConsumerState<CmsCameraViewerApp> createState() => _CmsCameraViewerAppState();
}

class _CmsCameraViewerAppState extends ConsumerState<CmsCameraViewerApp> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        await ref.read(gridStateProvider.notifier).flushPendingSave();
        await ref.read(backendManagerProvider).dispose();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    ref.read(backendManagerProvider).dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final darkScheme = ColorScheme.dark(
      primary: const Color(0xFF3B82F6),
      secondary: const Color(0xFF0EA5E9),
      surface: const Color(0xFF161920),
      error: const Color(0xFFEF4444),
    );

    return MaterialApp(
      title: 'CMS Camera Viewer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: darkScheme,
        scaffoldBackgroundColor: const Color(0xFF0F1115),
        cardColor: const Color(0xFF161920),
        dividerColor: const Color(0xFF262B36),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: Color(0xFF1F2430),
          contentTextStyle: TextStyle(color: Colors.white, fontSize: 12),
        ),
      ),
      home: const MainCmsScreen(),
    );
  }
}
