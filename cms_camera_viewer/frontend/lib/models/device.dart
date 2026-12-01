import 'camera_channel.dart';

/// Persisted NVR or standalone IP camera device with its child channels.
class DeviceModel {
  final int id;
  final String name;
  final String ip;
  final int port;
  final String onvifUrl;
  final String username;
  final String password;
  final String deviceType; // 'nvr' or 'camera'
  final String manufacturer;
  final String model;
  final String status; // 'online' | 'offline' | 'unknown'
  final String createdAt;
  final List<CameraChannel> channels;

  const DeviceModel({
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
    this.onvifUrl = '',
    this.username = '',
    this.password = '',
    this.deviceType = 'camera',
    this.manufacturer = '',
    this.model = '',
    this.status = 'unknown',
    this.createdAt = '',
    this.channels = const [],
  });

  bool get isNvr => deviceType == 'nvr';

  factory DeviceModel.fromJson(Map<String, dynamic> json) {
    final rawChannels = (json['channels'] as List<dynamic>?) ?? const [];
    return DeviceModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      ip: (json['ip'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 80,
      onvifUrl: (json['onvif_url'] as String?) ?? '',
      username: (json['username'] as String?) ?? '',
      password: (json['password'] as String?) ?? '',
      deviceType: (json['device_type'] as String?) ?? 'camera',
      manufacturer: (json['manufacturer'] as String?) ?? '',
      model: (json['model'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'unknown',
      createdAt: (json['created_at'] as String?) ?? '',
      channels: rawChannels
          .whereType<Map<String, dynamic>>()
          .map(CameraChannel.fromJson)
          .toList(),
    );
  }
}

/// Candidate device discovered via ONVIF WS-Discovery or port scan.
class DiscoveredDevice {
  final String ip;
  final int port;
  final String onvifUrl;
  final String name;
  final String manufacturer;
  final String model;
  final String deviceType;
  final String discoveryMethod;
  final List<int> openPorts;
  final bool isTailscale;

  const DiscoveredDevice({
    required this.ip,
    required this.port,
    required this.onvifUrl,
    required this.name,
    required this.manufacturer,
    required this.model,
    required this.deviceType,
    required this.discoveryMethod,
    required this.openPorts,
    required this.isTailscale,
  });

  factory DiscoveredDevice.fromJson(Map<String, dynamic> json) {
    final portsRaw = (json['open_ports'] as List<dynamic>?) ?? const [];
    return DiscoveredDevice(
      ip: (json['ip'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 80,
      onvifUrl: (json['onvif_url'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      manufacturer: (json['manufacturer'] as String?) ?? '',
      model: (json['model'] as String?) ?? '',
      deviceType: (json['device_type'] as String?) ?? 'camera',
      discoveryMethod: (json['discovery_method'] as String?) ?? 'port_scan',
      openPorts: portsRaw.map((e) => (e as num).toInt()).toList(),
      isTailscale: json['is_tailscale'] == true,
    );
  }
}

/// Result returned by /api/devices/probe-channels.
class ProbeChannelsResult {
  final String method;
  final String deviceType;
  final String manufacturer;
  final String model;
  final String warning;
  final List<CameraChannel> channels;

  const ProbeChannelsResult({
    required this.method,
    required this.deviceType,
    required this.manufacturer,
    required this.model,
    required this.warning,
    required this.channels,
  });

  factory ProbeChannelsResult.fromJson(Map<String, dynamic> json) {
    final rawChannels = (json['channels'] as List<dynamic>?) ?? const [];
    return ProbeChannelsResult(
      method: (json['method'] as String?) ?? 'onvif',
      deviceType: (json['device_type'] as String?) ?? 'camera',
      manufacturer: (json['manufacturer'] as String?) ?? '',
      model: (json['model'] as String?) ?? '',
      warning: (json['warning'] as String?) ?? '',
      channels: rawChannels
          .whereType<Map<String, dynamic>>()
          .map(CameraChannel.fromJson)
          .toList(),
    );
  }
}

/// Local or Tailscale IPv4 interface summary.
class NetworkInterfaceInfo {
  final String ip;
  final String subnet;
  final bool isTailscale;
  final String name;

  const NetworkInterfaceInfo({
    required this.ip,
    required this.subnet,
    required this.isTailscale,
    required this.name,
  });

  factory NetworkInterfaceInfo.fromJson(Map<String, dynamic> json) {
    return NetworkInterfaceInfo(
      ip: (json['ip'] as String?) ?? '',
      subnet: (json['subnet'] as String?) ?? '',
      isTailscale: json['is_tailscale'] == true,
      name: (json['name'] as String?) ?? '',
    );
  }
}
