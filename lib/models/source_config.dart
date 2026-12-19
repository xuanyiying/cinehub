enum SourceType { cms, html }

class SourceConfig {
  const SourceConfig({
    required this.id,
    required this.name,
    required this.type,
    this.apiBase = '',
    this.enabled = true,
    this.note,
  });

  final String id;
  final String name;
  final SourceType type;
  final String apiBase;
  final bool enabled;
  final String? note;

  static const String dyttId = 'builtin-dytt';
  static const String xiaopianId = 'builtin-xiaopian';
  static const String ffzyId = 'builtin-ffzy';
  static const String zy360Id = 'builtin-360zy';

  static const SourceConfig dyttSource = SourceConfig(
    id: dyttId,
    name: '电影天堂',
    type: SourceType.html,
    apiBase: 'https://www.dytt8899.com',
    enabled: true,
    note: '电影天堂官网资源：在线播放与磁力下载',
  );

  static const SourceConfig xiaopianSource = SourceConfig(
    id: xiaopianId,
    name: '小片网',
    type: SourceType.html,
    apiBase: 'https://www.xiaopian.net',
    enabled: true,
    note: '小片网（电影天堂同系）资源：在线播放与磁力下载',
  );

  static const SourceConfig ffzySource = SourceConfig(
    id: ffzyId,
    name: '非凡资源',
    type: SourceType.cms,
    apiBase: 'https://api.ffzyapi.com',
    enabled: true,
    note: '非凡资源采集接口（m3u8）：域名失效时可在片源管理中编辑接口地址',
  );

  static const SourceConfig zy360Source = SourceConfig(
    id: zy360Id,
    name: '360资源',
    type: SourceType.cms,
    apiBase: 'https://360zy.com',
    enabled: true,
    note: '360资源采集接口（m3u8）：域名失效时可在片源管理中编辑接口地址',
  );

  bool get isHtml => type == SourceType.html;

  String get typeLabel {
    switch (type) {
      case SourceType.cms:
        return 'CMS 接口';
      case SourceType.html:
        return '站点抓取';
    }
  }

  SourceConfig copyWith({
    String? name,
    String? apiBase,
    bool? enabled,
    String? note,
  }) {
    return SourceConfig(
      id: id,
      name: name ?? this.name,
      type: type,
      apiBase: apiBase ?? this.apiBase,
      enabled: enabled ?? this.enabled,
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'apiBase': apiBase,
        'enabled': enabled,
        'note': note,
      };

  factory SourceConfig.fromJson(Map<String, dynamic> json) {
    return SourceConfig(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '未命名片源',
      type: switch (json['type']?.toString()) {
        'html' => SourceType.html,
        _ => SourceType.cms,
      },
      apiBase: json['apiBase']?.toString() ?? '',
      enabled: json['enabled'] as bool? ?? true,
      note: json['note']?.toString(),
    );
  }
}
