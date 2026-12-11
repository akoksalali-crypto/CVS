import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/camera_channel.dart';
import '../models/device.dart';
import '../models/grid_layout.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;

  const ApiException(this.statusCode, this.message);

  @override
  String toString() => message;
}

/// Typed HTTP client communicating exclusively with the local FastAPI backend.
class CmsApiClient {
  final String baseUrl;
  final http.Client _client;

  CmsApiClient({
    required this.baseUrl,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Map<String, dynamic> _decodeJson(http.Response resp) {
    final text = utf8.decode(resp.bodyBytes);
    final dynamic parsed = text.isNotEmpty ? jsonDecode(text) : {};
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return parsed is Map<String, dynamic> ? parsed : <String, dynamic>{};
    }
    final detail = parsed is Map<String, dynamic>
        ? (parsed['detail']?.toString() ?? 'İstek başarısız (${resp.statusCode})')
        : 'İstek başarısız (${resp.statusCode})';
    throw ApiException(resp.statusCode, detail);
  }

  Future<List<NetworkInterfaceInfo>> getNetworkInterfaces() async {
    final resp = await _client
        .get(_uri('/api/network/interfaces'))
        .timeout(const Duration(seconds: 6));
    final data = _decodeJson(resp);
    final items = (data['interfaces'] as List<dynamic>?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(NetworkInterfaceInfo.fromJson)
        .toList();
  }

  Future<List<DiscoveredDevice>> discoverDevices({
    String subnet = '',
    bool enableOnvif = true,
    bool enablePortScan = true,
    double timeout = 3.0,
  }) async {
    final resp = await _client
        .post(
          _uri('/api/discover'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'subnet': subnet,
            'enable_onvif': enableOnvif,
            'enable_port_scan': enablePortScan,
            'timeout': timeout,
          }),
        )
        .timeout(const Duration(seconds: 45));
    final data = _decodeJson(resp);
    final items = (data['devices'] as List<dynamic>?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(DiscoveredDevice.fromJson)
        .toList();
  }

  Future<ProbeChannelsResult> probeChannels({
    required String ip,
    int port = 80,
    String onvifUrl = '',
    String username = '',
    String password = '',
    int rtspPort = 554,
  }) async {
    final resp = await _client
        .post(
          _uri('/api/devices/probe-channels'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'ip': ip,
            'port': port,
            'onvif_url': onvifUrl,
            'username': username,
            'password': password,
            'rtsp_port': rtspPort,
          }),
        )
        .timeout(const Duration(seconds: 60));
    final data = _decodeJson(resp);
    return ProbeChannelsResult.fromJson(data);
  }

  Future<List<DeviceModel>> listDevices() async {
    final resp = await _client
        .get(_uri('/api/devices'))
        .timeout(const Duration(seconds: 8));
    final data = _decodeJson(resp);
    final items = (data['devices'] as List<dynamic>?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(DeviceModel.fromJson)
        .toList();
  }

  Future<DeviceModel> createDevice({
    required String name,
    required String ip,
    int port = 80,
    String onvifUrl = '',
    String username = '',
    String password = '',
    String deviceType = 'camera',
    String manufacturer = '',
    String model = '',
    String status = 'online',
    required List<CameraChannel> channels,
  }) async {
    final resp = await _client
        .post(
          _uri('/api/devices'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'name': name,
            'ip': ip,
            'port': port,
            'onvif_url': onvifUrl,
            'username': username,
            'password': password,
            'device_type': deviceType,
            'manufacturer': manufacturer,
            'model': model,
            'status': status,
            'channels': channels.map((c) => c.toCreateJson()).toList(),
          }),
        )
        .timeout(const Duration(seconds: 10));
    final data = _decodeJson(resp);
    return DeviceModel.fromJson(data['device'] as Map<String, dynamic>);
  }

  Future<void> deleteDevice(int deviceId) async {
    final resp = await _client
        .delete(_uri('/api/devices/$deviceId'))
        .timeout(const Duration(seconds: 8));
    _decodeJson(resp);
  }

  Future<List<GridLayoutPreset>> listLayouts() async {
    final resp = await _client
        .get(_uri('/api/layouts'))
        .timeout(const Duration(seconds: 8));
    final data = _decodeJson(resp);
    final items = (data['layouts'] as List<dynamic>?) ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(GridLayoutPreset.fromJson)
        .toList();
  }

  Future<GridLayoutPreset> saveLayout({
    required String name,
    required int gridSize,
    required List<GridSlotItem> cells,
  }) async {
    final resp = await _client
        .post(
          _uri('/api/layouts'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'name': name,
            'grid_size': gridSize,
            'cells': cells.map((c) => c.toJson()).toList(),
          }),
        )
        .timeout(const Duration(seconds: 8));
    final data = _decodeJson(resp);
    return GridLayoutPreset.fromJson(data['layout'] as Map<String, dynamic>);
  }

  Future<void> deleteLayout(int layoutId) async {
    final resp = await _client
        .delete(_uri('/api/layouts/$layoutId'))
        .timeout(const Duration(seconds: 8));
    _decodeJson(resp);
  }

  Future<GridSessionState> getGridSession() async {
    final resp = await _client
        .get(_uri('/api/session/grid'))
        .timeout(const Duration(seconds: 8));
    final data = _decodeJson(resp);
    return GridSessionState.fromJson(data);
  }

  Future<void> saveGridSession(GridSessionState session) async {
    final resp = await _client
        .put(
          _uri('/api/session/grid'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(session.toJson()),
        )
        .timeout(const Duration(seconds: 8));
    _decodeJson(resp);
  }

  Future<void> notifyHiddenToTray() async {
    try {
      final resp = await _client
          .post(_uri('/api/tray/notify-hidden'))
          .timeout(const Duration(seconds: 3));
      _decodeJson(resp);
    } catch (_) {}
  }

  Future<void> notifyRestoredFromTray() async {
    try {
      final resp = await _client
          .post(_uri('/api/tray/notify-restored'))
          .timeout(const Duration(seconds: 3));
      _decodeJson(resp);
    } catch (_) {}
  }

  Future<void> ptzMove({
    required int channelId,
    required String direction,
    double speed = 0.5,
  }) async {
    final resp = await _client
        .post(
          _uri('/api/ptz/move'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'channel_id': channelId,
            'direction': direction,
            'speed': speed,
          }),
        )
        .timeout(const Duration(seconds: 5));
    _decodeJson(resp);
  }

  Future<void> ptzStop({required int channelId}) async {
    final resp = await _client
        .post(
          _uri('/api/ptz/stop'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'channel_id': channelId}),
        )
        .timeout(const Duration(seconds: 5));
    _decodeJson(resp);
  }
}
