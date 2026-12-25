class Episode {
  const Episode({required this.name, required this.url});

  final String name;
  final String url;

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  factory Episode.fromJson(Map<String, dynamic> json) => Episode(
        name: json['name']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
      );
}

class PlaySource {
  const PlaySource({required this.name, required this.episodes});

  final String name;
  final List<Episode> episodes;
}

class VideoItem {
  const VideoItem({
    required this.id,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    this.poster,
    this.remarks,
    this.year,
    this.area,
    this.typeName,
    this.actor,
    this.director,
    this.description,
    this.score,
  });

  final String id;
  final String sourceId;
  final String sourceName;
  final String title;
  final String? poster;
  final String? remarks;
  final String? year;
  final String? area;
  final String? typeName;
  final String? actor;
  final String? director;
  final String? description;
  final String? score;

  String get key => '$sourceId:$id';

  VideoItem copyWith({String? poster}) => VideoItem(
        id: id,
        sourceId: sourceId,
        sourceName: sourceName,
        title: title,
        poster: poster ?? this.poster,
        remarks: remarks,
        year: year,
        area: area,
        typeName: typeName,
        actor: actor,
        director: director,
        description: description,
        score: score,
      );

  String get metaLine {
    final parts = <String>[
      if (year != null && year!.isNotEmpty) year!,
      if (area != null && area!.isNotEmpty) area!,
      if (typeName != null && typeName!.isNotEmpty) typeName!,
    ];
    return parts.join(' · ');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceId': sourceId,
        'sourceName': sourceName,
        'title': title,
        'poster': poster,
        'remarks': remarks,
        'year': year,
        'area': area,
        'typeName': typeName,
        'actor': actor,
        'director': director,
        'description': description,
        'score': score,
      };

  factory VideoItem.fromJson(Map<String, dynamic> json) => VideoItem(
        id: json['id']?.toString() ?? '',
        sourceId: json['sourceId']?.toString() ?? '',
        sourceName: json['sourceName']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        poster: json['poster']?.toString(),
        remarks: json['remarks']?.toString(),
        year: json['year']?.toString(),
        area: json['area']?.toString(),
        typeName: json['typeName']?.toString(),
        actor: json['actor']?.toString(),
        director: json['director']?.toString(),
        description: json['description']?.toString(),
        score: json['score']?.toString(),
      );
}

class VideoDetail {
  const VideoDetail({required this.item, required this.playSources});

  final VideoItem item;
  final List<PlaySource> playSources;
}

class VideoCategory {
  const VideoCategory({required this.id, required this.name, required this.sourceId});

  final String id;
  final String name;
  final String sourceId;
}

class VideoPage {
  const VideoPage({
    required this.items,
    required this.page,
    required this.pageCount,
    required this.total,
  });

  final List<VideoItem> items;
  final int page;
  final int pageCount;
  final int total;
}
