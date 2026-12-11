import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'providers/cms_providers.dart';
import 'screens/main_cms_screen.dart';
import 'services/window_tray_bridge.dart';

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
  late final WindowTrayBridge _trayBridge;

  @override
  void initState() {
    super.initState();
    _trayBridge = WindowTrayBridge(
      onHiddenToTray: _handleHiddenToTray,
      onRestoredFromTray: _handleRestoredFromTray,
    );
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        await ref.read(gridStateProvider.notifier).flushPendingSave();
        await ref.read(backendManagerProvider).dispose();
        return AppExitResponse.exit;
      },
    );
  }

  Future<void> _handleHiddenToTray() async {
    if (!mounted) return;
    ref.read(windowHiddenToTrayProvider.notifier).state = true;
    await ref.read(gridStateProvider.notifier).flushPendingSave();
    await ref.read(apiClientProvider).notifyHiddenToTray();
  }

  void _handleRestoredFromTray() {
    if (!mounted) return;
    ref.read(windowHiddenToTrayProvider.notifier).state = false;
    ref.read(apiClientProvider).notifyRestoredFromTray();
  }

  @override
  void dispose() {
    _trayBridge.dispose();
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
