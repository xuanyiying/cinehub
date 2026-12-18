enum SourceType { demo, cms }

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

  static const String demoId = 'builtin-demo';

  static const SourceConfig demoSource = SourceConfig(
    id: demoId,
    name: '开放片库 · 内置',
    type: SourceType.demo,
    apiBase: '',
    enabled: true,
    note: '开放版权演示影片：Blender 开放电影与示例短片',
  );

  bool get isDemo => type == SourceType.demo;

  String get typeLabel => isDemo ? '内置' : 'CMS 接口';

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
      type: json['type'] == 'demo' ? SourceType.demo : SourceType.cms,
      apiBase: json['apiBase']?.toString() ?? '',
      enabled: json['enabled'] as bool? ?? true,
      note: json['note']?.toString(),
    );
  }
}
