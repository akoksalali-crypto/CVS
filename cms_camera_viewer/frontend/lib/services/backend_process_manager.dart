import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Manages the lifecycle of the local Python FastAPI discovery & ONVIF microservice.
class BackendProcessManager {
  final int port;
  final String host;

  Process? _process;
  bool _ownsProcess = false;
  bool _isReady = false;
  String? _lastError;
  final List<String> _recentLogs = [];

  BackendProcessManager({
    this.host = '127.0.0.1',
    this.port = 8765,
  });

  String get baseUrl => 'http://$host:$port';
  bool get isReady => _isReady;
  bool get ownsProcess => _ownsProcess;
  String? get lastError => _lastError;
  List<String> get recentLogs => List.unmodifiable(_recentLogs);

  /// Check if the backend is already alive; if not, spawn it and wait until healthy.
  Future<bool> ensureStarted() async {
    _lastError = null;
    if (await checkHealth()) {
      _isReady = true;
      _ownsProcess = false;
      return true;
    }

    final backendDir = _findBackendDirectory();
    if (backendDir == null) {
      _lastError =
          'Backend klasörü (backend/main.py) bulunamadı. CMS_BACKEND_DIR ayarını kontrol edin.';
      _isReady = false;
      return false;
    }

    final pythonExe = _findPythonExecutable(backendDir);
    try {
      _process = await Process.start(
        pythonExe,
        ['-m', 'uvicorn', 'main:app', '--host', host, '--port', '$port'],
        workingDirectory: backendDir,
        environment: {
          ...Platform.environment,
          'CMS_BACKEND_PORT': '$port',
          'PYTHONUNBUFFERED': '1',
        },
        mode: ProcessStartMode.normal,
      );
      _ownsProcess = true;

      _process!.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_appendLog);
      _process!.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_appendLog);

      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(deadline)) {
        if (await checkHealth()) {
          _isReady = true;
          return true;
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }

      _lastError =
          'Yerel servis başlatıldı ancak yanıt vermedi (${_recentLogs.isNotEmpty ? _recentLogs.last : "zaman aşımı"}).';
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

  void _appendLog(String line) {
    if (line.trim().isEmpty) return;
    _recentLogs.add(line);
    if (_recentLogs.length > 40) {
      _recentLogs.removeAt(0);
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

  String _findPythonExecutable(String backendDir) {
    final sep = Platform.pathSeparator;
    final venvPython = File('$backendDir${sep}venv${sep}Scripts${sep}python.exe');
    if (venvPython.existsSync()) {
      return venvPython.path;
    }
    final unixVenv = File('$backendDir${sep}venv${sep}bin${sep}python');
    if (unixVenv.existsSync()) {
      return unixVenv.path;
    }
    return 'python';
  }

  /// Terminate the managed Python backend process tree cleanly on app exit.
  Future<void> dispose() async {
    final proc = _process;
    _process = null;
    if (!_ownsProcess || proc == null) {
      return;
    }
    _ownsProcess = false;
    final pid = proc.pid;
    try {
      proc.kill(ProcessSignal.sigterm);
    } catch (_) {}

    if (Platform.isWindows) {
      try {
        await Process.run('taskkill', ['/PID', '$pid', '/T', '/F']);
      } catch (_) {}
    }
  }
}
