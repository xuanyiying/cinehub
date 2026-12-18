import 'video.dart';

class HistoryEntry {
  const HistoryEntry({
    required this.video,
    required this.playSourceIndex,
    required this.episodeIndex,
    required this.episodeName,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
  });

  final VideoItem video;
  final int playSourceIndex;
  final int episodeIndex;
  final String episodeName;
  final int positionMs;
  final int durationMs;
  final DateTime updatedAt;

  String get key => video.key;

  double get progress {
    if (durationMs <= 0) return 0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => {
        'video': video.toJson(),
        'playSourceIndex': playSourceIndex,
        'episodeIndex': episodeIndex,
        'episodeName': episodeName,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
      };

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
        video: VideoItem.fromJson(
          Map<String, dynamic>.from(json['video'] as Map? ?? const {}),
        ),
        playSourceIndex: _toInt(json['playSourceIndex']),
        episodeIndex: _toInt(json['episodeIndex']),
        episodeName: json['episodeName']?.toString() ?? '',
        positionMs: _toInt(json['positionMs']),
        durationMs: _toInt(json['durationMs']),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(_toInt(json['updatedAt'])),
      );

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
