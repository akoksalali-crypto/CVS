import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Manages connection to the local tray-hosted Python FastAPI microservice.
class BackendProcessManager {
  final int port;
  final String host;

  bool _isReady = false;
  String? _lastError;

  BackendProcessManager({
    this.host = '127.0.0.1',
    this.port = 8765,
  });

  String get baseUrl => 'http://$host:$port';
  bool get isReady => _isReady;
  String? get lastError => _lastError;

  /// Check if the tray backend is already alive; if not, spawn it detached via pythonw.
  Future<bool> ensureStarted() async {
    _lastError = null;
    if (await checkHealth()) {
      _isReady = true;
      return true;
    }

    final backendDir = _findBackendDirectory();
    if (backendDir == null) {
      _lastError =
          'Backend klasörü (backend/main.py) bulunamadı. CMS_BACKEND_DIR ayarını kontrol edin.';
      _isReady = false;
      return false;
    }

    final pythonExe = _findPythonGuiExecutable(backendDir);
    try {
      await Process.start(
        pythonExe,
        ['main.py', '--quiet-dup', '--port', '$port'],
        workingDirectory: backendDir,
        environment: {
          ...Platform.environment,
          'CMS_BACKEND_PORT': '$port',
          'PYTHONUNBUFFERED': '1',
        },
        mode: ProcessStartMode.detached,
      );

      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(deadline)) {
        if (await checkHealth()) {
          _isReady = true;
          return true;
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }

      _lastError = 'Yerel servis başlatıldı ancak yanıt vermedi (zaman aşımı).';
      _isReady = false;
      return false;
    } catch (e) {
      _lastError = 'Python FastAPI servisi başlatılamadı: $e';
      _isReady = false;
      return false;
    }
  }

  /// Probe /api/health with a short timeout.
  Future<bool> checkHealth() async {
    try {
      final resp = await http
          .get(Uri.parse('$baseUrl/api/health'))
          .timeout(const Duration(seconds: 2));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  String? _findBackendDirectory() {
    final envDir = Platform.environment['CMS_BACKEND_DIR'];
    if (envDir != null && envDir.isNotEmpty) {
      final candidate = Directory(envDir);
      if (File('${candidate.path}${Platform.pathSeparator}main.py')
          .existsSync()) {
        return candidate.path;
      }
    }

    final searchRoots = <Directory>[
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];

    for (final root in searchRoots) {
      var dir = root;
      for (var depth = 0; depth < 8; depth++) {
        final direct = Directory('${dir.path}${Platform.pathSeparator}backend');
        if (File('${direct.path}${Platform.pathSeparator}main.py')
            .existsSync()) {
          return direct.path;
        }
        final nested = Directory(
          '${dir.path}${Platform.pathSeparator}cms_camera_viewer${Platform.pathSeparator}backend',
        );
        if (File('${nested.path}${Platform.pathSeparator}main.py')
            .existsSync()) {
          return nested.path;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }

  String _findPythonGuiExecutable(String backendDir) {
    final sep = Platform.pathSeparator;
    if (Platform.isWindows) {
      final venvPythonW =
          File('$backendDir${sep}venv${sep}Scripts${sep}pythonw.exe');
      if (venvPythonW.existsSync()) {
        return venvPythonW.path;
      }
      final venvPython =
          File('$backendDir${sep}venv${sep}Scripts${sep}python.exe');
      if (venvPython.existsSync()) {
        return venvPython.path;
      }
      return 'pythonw';
    }
    final unixVenv = File('$backendDir${sep}venv${sep}bin${sep}python');
    if (unixVenv.existsSync()) {
      return unixVenv.path;
    }
    return 'python';
  }

  /// Detached tray backend owns its own lifecycle; window hide/exit keeps tray alive.
  Future<void> dispose() async {}
}
