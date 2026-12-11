import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../models/camera_channel.dart';

enum _StreamHealth { connecting, online, disconnected }

/// Single hardware-accelerated camera cell with dual-stream switching,
/// 5-second watchdog reconnect, digital zoom/pan, OSD, and snapshot export.
class CameraTile extends StatefulWidget {
  final int slotIndex;
  final CameraChannel channel;
  final bool useMainStream;
  final bool isSelected;
  final bool isFullscreen;
  final VoidCallback onSelect;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onClose;

  const CameraTile({
    super.key,
    required this.slotIndex,
    required this.channel,
    required this.useMainStream,
    required this.isSelected,
    required this.isFullscreen,
    required this.onSelect,
    required this.onToggleFullscreen,
    required this.onClose,
  });

  @override
  State<CameraTile> createState() => _CameraTileState();
}

class _CameraTileState extends State<CameraTile> {
  late final Player _player;
  late final VideoController _videoController;
  final TransformationController _transformController =
      TransformationController();

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _reconnectTimer;
  Timer? _stallWatchdogTimer;

  _StreamHealth _health = _StreamHealth.connecting;
  bool _isHovered = false;
  bool _isMuted = true;
  bool _isConfigured = false;
  bool _disposed = false;
  int _retryCount = 0;
  int _videoWidth = 0;
  int _videoHeight = 0;
  double _fps = 0;
  double _zoomScale = 1.0;
  String _activeUrl = '';
  DateTime _lastFrameActivity = DateTime.now();

  @override
  void initState() {
    super.initState();
    _player = Player(
      configuration: const PlayerConfiguration(
        logLevel: MPVLogLevel.warn,
      ),
    );
    _videoController = VideoController(_player);
    _bindStreams();
    _initAndPlay();
  }

  @override
  void didUpdateWidget(covariant CameraTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextUrl = widget.channel.streamUrl(main: widget.useMainStream);
    if (oldWidget.channel.id != widget.channel.id ||
        oldWidget.useMainStream != widget.useMainStream ||
        nextUrl != _activeUrl) {
      _resetZoom();
      _openCurrentStream(resetRetry: true);
    }
  }

  void _bindStreams() {
    _subs.add(
      _player.stream.playing.listen((playing) {
        if (!mounted || _disposed) return;
        if (playing) {
          _lastFrameActivity = DateTime.now();
          _reconnectTimer?.cancel();
          setState(() {
            _health = _StreamHealth.online;
            _retryCount = 0;
          });
        }
      }),
    );

    _subs.add(
      _player.stream.width.listen((w) {
        if (!mounted || _disposed) return;
        if (w != null && w > 0) {
          _lastFrameActivity = DateTime.now();
          if (_videoWidth != w || _health != _StreamHealth.online) {
            setState(() {
              _videoWidth = w;
              _health = _StreamHealth.online;
              _retryCount = 0;
            });
          }
        }
      }),
    );

    _subs.add(
      _player.stream.height.listen((h) {
        if (!mounted || _disposed) return;
        if (h != null && h > 0 && _videoHeight != h) {
          setState(() => _videoHeight = h);
        }
      }),
    );

    _subs.add(
      _player.stream.videoParams.listen((params) {
        if (!mounted || _disposed) return;
        final w = params.w ?? 0;
        final h = params.h ?? 0;
        final dw = params.dw ?? w;
        final dh = params.dh ?? h;
        final nextW = dw > 0 ? dw : w;
        final nextH = dh > 0 ? dh : h;
        if (nextW > 0 && nextH > 0) {
          _lastFrameActivity = DateTime.now();
          setState(() {
            _videoWidth = nextW;
            _videoHeight = nextH;
            _health = _StreamHealth.online;
          });
        }
      }),
    );

    _subs.add(
      _player.stream.completed.listen((completed) {
        if (!mounted || _disposed) return;
        if (completed) {
          _scheduleReconnect();
        }
      }),
    );

    _subs.add(
      _player.stream.error.listen((err) {
        if (!mounted || _disposed) return;
        if (err.isNotEmpty) {
          _scheduleReconnect();
        }
      }),
    );

    // Watchdog: if stream stays connecting/stalled for > 12s, trigger reconnect cycle.
    _stallWatchdogTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!mounted || _disposed) return;
      final elapsed = DateTime.now().difference(_lastFrameActivity).inSeconds;
      if (_health == _StreamHealth.connecting && elapsed >= 12) {
        _scheduleReconnect();
      } else if (_health == _StreamHealth.online &&
          !_player.state.playing &&
          elapsed >= 10) {
        _scheduleReconnect();
      } else if (_health == _StreamHealth.online &&
          _player.platform is NativePlayer) {
        try {
          final rawFps = await (_player.platform as NativePlayer)
              .getProperty('estimated-vf-fps');
          final parsed = double.tryParse(rawFps);
          if (parsed != null && parsed > 0 && mounted && !_disposed) {
            setState(() => _fps = parsed);
          }
        } catch (_) {}
      }
    });
  }

  Future<void> _configureMpvProperties() async {
    if (_isConfigured) return;
    _isConfigured = true;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('hwdec', 'auto-safe');
      await platform.setProperty('profile', 'low-latency');
      await platform.setProperty('untimed', 'yes');
      await platform.setProperty('cache', 'no');
      await platform.setProperty('framedrop', 'vo');
      await platform.setProperty(
        'demuxer-lavf-o',
        'rtsp_transport=tcp,stimeout=5000000',
      );
      await platform.setProperty('network-timeout', '5');
      await platform.setProperty('audio-buffer', '0.1');
    }
    await _player.setVolume(_isMuted ? 0.0 : 100.0);
  }

  Future<void> _initAndPlay() async {
    await _configureMpvProperties();
    await _openCurrentStream(resetRetry: true);
  }

  Future<void> _openCurrentStream({bool resetRetry = false}) async {
    if (_disposed) return;
    final url = widget.channel.streamUrl(main: widget.useMainStream);
    _activeUrl = url;
    _lastFrameActivity = DateTime.now();

    if (resetRetry) {
      _reconnectTimer?.cancel();
      _retryCount = 0;
    }

    if (url.isEmpty) {
      if (mounted) {
        setState(() => _health = _StreamHealth.disconnected);
      }
      return;
    }

    if (mounted) {
      setState(() => _health = _StreamHealth.connecting);
    }

    try {
      await _configureMpvProperties();
      await _player.open(Media(url), play: true);
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || !mounted) return;
    if (_reconnectTimer?.isActive ?? false) return;

    setState(() {
      _health = _StreamHealth.disconnected;
      _retryCount += 1;
    });

    _reconnectTimer = Timer(const Duration(seconds: 5), () {
      if (_disposed || !mounted) return;
      _openCurrentStream(resetRetry: false);
    });
  }

  Future<void> _toggleMute() async {
    final nextMuted = !_isMuted;
    setState(() => _isMuted = nextMuted);
    await _player.setVolume(nextMuted ? 0.0 : 100.0);
  }

  Future<void> _takeSnapshot() async {
    try {
      final bytes = await _player.screenshot(format: 'image/png');
      if (bytes == null || bytes.isEmpty) {
        _showToast('Ekran görüntüsü henüz alınamadı (akış hazır değil).');
        return;
      }

      final docsDir = await getApplicationDocumentsDirectory();
      final snapDir = Directory(
        '${docsDir.path}${Platform.pathSeparator}CMS_Snapshots',
      );
      if (!snapDir.existsSync()) {
        snapDir.createSync(recursive: true);
      }
      final safeName = widget.channel.name
          .replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final file = File(
        '${snapDir.path}${Platform.pathSeparator}${safeName}_$stamp.png',
      );
      await file.writeAsBytes(bytes, flush: true);
      _showToast('Snapshot kaydedildi: ${file.path}');
    } catch (e) {
      _showToast('Snapshot hatası: $e');
    }
  }

  void _showToast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _handleWheelZoom(PointerScrollEvent event, Size size) {
    final factor = event.scrollDelta.dy < 0 ? 1.18 : 0.85;
    final nextScale = (_zoomScale * factor).clamp(1.0, 6.0);
    if ((nextScale - _zoomScale).abs() < 0.001) return;

    if (nextScale <= 1.02) {
      _resetZoom();
      return;
    }

    final focal = event.localPosition;
    final ratio = nextScale / _zoomScale;
    final current = _transformController.value.clone();
    final next = Matrix4.identity()
      ..translateByDouble(focal.dx, focal.dy, 0, 1)
      ..scaleByDouble(ratio, ratio, 1, 1)
      ..translateByDouble(-focal.dx, -focal.dy, 0, 1)
      ..multiply(current);

    setState(() => _zoomScale = nextScale);
    _transformController.value = next;
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
    if (mounted && _zoomScale != 1.0) {
      setState(() => _zoomScale = 1.0);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _stallWatchdogTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _transformController.dispose();
    _player.dispose();
    super.dispose();
  }

  Color _statusColor() {
    switch (_health) {
      case _StreamHealth.online:
        return const Color(0xFF22C55E);
      case _StreamHealth.connecting:
        return const Color(0xFFF59E0B);
      case _StreamHealth.disconnected:
        return const Color(0xFFEF4444);
    }
  }

  String _resolutionLabel() {
    if (_videoWidth > 0 && _videoHeight > 0) {
      final fpsPart = _fps > 0 ? ' • ${_fps.toStringAsFixed(0)} FPS' : '';
      return '${_videoWidth}x$_videoHeight$fpsPart';
    }
    final fallback = widget.useMainStream
        ? widget.channel.resolutionMain
        : widget.channel.resolutionSub;
    return fallback.isNotEmpty ? fallback : (widget.useMainStream ? 'MAIN' : 'SUB');
  }

  @override
  Widget build(BuildContext context) {
    final borderColor = widget.isSelected
        ? const Color(0xFF3B82F6)
        : const Color(0xFF262B36);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onSelect,
        onDoubleTap: widget.onToggleFullscreen,
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0A0C10),
            border: Border.all(
              color: borderColor,
              width: widget.isSelected ? 1.8 : 1.0,
            ),
          ),
          clipBehavior: Clip.hardEdge,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    _handleWheelZoom(event, constraints.biggest);
                  }
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    InteractiveViewer(
                      transformationController: _transformController,
                      minScale: 1.0,
                      maxScale: 6.0,
                      panEnabled: _zoomScale > 1.02,
                      scaleEnabled: false,
                      onInteractionEnd: (_) {
                        final s =
                            _transformController.value.getMaxScaleOnAxis();
                        if (mounted) {
                          setState(() => _zoomScale = s);
                        }
                      },
                      child: Video(
                        controller: _videoController,
                        controls: NoVideoControls,
                        fit: BoxFit.contain,
                      ),
                    ),

                    // Watchdog / connecting non-blocking status overlay
                    if (_health != _StreamHealth.online)
                      Container(
                        color: Colors.black.withValues(alpha: 0.45),
                        alignment: Alignment.center,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF161920).withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF2E3442)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: _statusColor(),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _health == _StreamHealth.disconnected
                                    ? 'Yeniden bağlanıyor... (#$_retryCount)'
                                    : 'Akışa bağlanılıyor...',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Bottom-left permanent subtle OSD
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: _statusColor(),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 180),
                              child: Text(
                                widget.channel.name,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: widget.useMainStream
                                    ? const Color(0xFF2563EB)
                                    : const Color(0xFF334155),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                widget.useMainStream ? 'MAIN' : 'SUB',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (_zoomScale > 1.05) ...[
                              const SizedBox(width: 5),
                              InkWell(
                                onTap: _resetZoom,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0EA5E9),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: Text(
                                    '${_zoomScale.toStringAsFixed(1)}x ↺',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    // Hover quick-action top bar
                    if (_isHovered)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.82),
                                Colors.black.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      widget.channel.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      _resolutionLabel(),
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              _TileActionButton(
                                icon: Icons.camera_alt_outlined,
                                tooltip: 'Ekran Görüntüsü (PNG)',
                                onPressed: _takeSnapshot,
                              ),
                              _TileActionButton(
                                icon: _isMuted
                                    ? Icons.volume_off_outlined
                                    : Icons.volume_up_outlined,
                                tooltip: _isMuted ? 'Sesi Aç' : 'Sesi Kapat',
                                onPressed: _toggleMute,
                              ),
                              _TileActionButton(
                                icon: Icons.refresh,
                                tooltip: 'Yeniden Bağlan',
                                onPressed: () =>
                                    _openCurrentStream(resetRetry: true),
                              ),
                              _TileActionButton(
                                icon: widget.isFullscreen
                                    ? Icons.fullscreen_exit
                                    : Icons.fullscreen,
                                tooltip: widget.isFullscreen
                                    ? 'Matrise Dön'
                                    : 'Tam Odak (Main Stream)',
                                onPressed: widget.onToggleFullscreen,
                              ),
                              _TileActionButton(
                                icon: Icons.close,
                                tooltip: 'Akışı Kapat',
                                onPressed: widget.onClose,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TileActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _TileActionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(icon, size: 15, color: Colors.white),
        ),
      ),
    );
  }
}
