/// Represents a single video channel (on an NVR or standalone IP camera).
class CameraChannel {
  final int id;
  final int deviceId;
  final int channelIndex;
  final String name;
  final String profileTokenMain;
  final String profileTokenSub;
  final String mainStreamUrl;
  final String subStreamUrl;
  final String resolutionMain;
  final String resolutionSub;
  final bool ptzSupported;
  final bool enabled;

  const CameraChannel({
    required this.id,
    required this.deviceId,
    required this.channelIndex,
    required this.name,
    this.profileTokenMain = '',
    this.profileTokenSub = '',
    required this.mainStreamUrl,
    required this.subStreamUrl,
    this.resolutionMain = '',
    this.resolutionSub = '',
    this.ptzSupported = false,
    this.enabled = true,
  });

  factory CameraChannel.fromJson(Map<String, dynamic> json) {
    return CameraChannel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      deviceId: (json['device_id'] as num?)?.toInt() ?? 0,
      channelIndex: (json['channel_index'] as num?)?.toInt() ?? 1,
      name: (json['name'] as String?) ?? 'Kanal',
      profileTokenMain: (json['profile_token_main'] as String?) ?? '',
      profileTokenSub: (json['profile_token_sub'] as String?) ?? '',
      mainStreamUrl: (json['main_stream_url'] as String?) ?? '',
      subStreamUrl: (json['sub_stream_url'] as String?) ?? '',
      resolutionMain: (json['resolution_main'] as String?) ?? '',
      resolutionSub: (json['resolution_sub'] as String?) ?? '',
      ptzSupported: json['ptz_supported'] == true || json['ptz_supported'] == 1,
      enabled: json['enabled'] == null ||
          json['enabled'] == true ||
          json['enabled'] == 1,
    );
  }

  Map<String, dynamic> toCreateJson() {
    return {
      'channel_index': channelIndex,
      'name': name,
      'profile_token_main': profileTokenMain,
      'profile_token_sub': profileTokenSub,
      'main_stream_url': mainStreamUrl,
      'sub_stream_url': subStreamUrl,
      'resolution_main': resolutionMain,
      'resolution_sub': resolutionSub,
      'ptz_supported': ptzSupported,
      'enabled': enabled,
    };
  }

  /// Return the appropriate RTSP URL for dual-stream switching.
  String streamUrl({required bool main}) {
    if (main) {
      return mainStreamUrl.isNotEmpty ? mainStreamUrl : subStreamUrl;
    }
    return subStreamUrl.isNotEmpty ? subStreamUrl : mainStreamUrl;
  }

  CameraChannel copyWith({
    int? id,
    int? deviceId,
    int? channelIndex,
    String? name,
    String? profileTokenMain,
    String? profileTokenSub,
    String? mainStreamUrl,
    String? subStreamUrl,
    String? resolutionMain,
    String? resolutionSub,
    bool? ptzSupported,
    bool? enabled,
  }) {
    return CameraChannel(
      id: id ?? this.id,
      deviceId: deviceId ?? this.deviceId,
      channelIndex: channelIndex ?? this.channelIndex,
      name: name ?? this.name,
      profileTokenMain: profileTokenMain ?? this.profileTokenMain,
      profileTokenSub: profileTokenSub ?? this.profileTokenSub,
      mainStreamUrl: mainStreamUrl ?? this.mainStreamUrl,
      subStreamUrl: subStreamUrl ?? this.subStreamUrl,
      resolutionMain: resolutionMain ?? this.resolutionMain,
      resolutionSub: resolutionSub ?? this.resolutionSub,
      ptzSupported: ptzSupported ?? this.ptzSupported,
      enabled: enabled ?? this.enabled,
    );
  }
}
