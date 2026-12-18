import '../models/source_config.dart';
import '../models/video.dart';
import 'source_exception.dart';

/// 内置开放片库：全部为开放版权（CC 协议）影片与公开示例短片，可直接播放。
class DemoSource {
  const DemoSource();

  static const String _base =
      'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample';

  static const List<VideoCategory> categories = [
    VideoCategory(id: '1', name: '动画短片', sourceId: SourceConfig.demoId),
    VideoCategory(id: '2', name: '精彩短片', sourceId: SourceConfig.demoId),
    VideoCategory(id: '3', name: '汽车生活', sourceId: SourceConfig.demoId),
  ];

  static const List<VideoDetail> _library = [
    VideoDetail(
      item: VideoItem(
        id: 'demo-big-buck-bunny',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'Big Buck Bunny',
        poster: '$_base/images/BigBuckBunny.jpg',
        remarks: 'HD · 中字',
        year: '2008',
        area: '美国 / 荷兰',
        typeName: '动画短片',
        actor: 'Blender Foundation',
        director: 'Sacha Goedegebure',
        score: '8.4',
        description:
            '一只体型庞大却心地善良的兔子，在森林里被三只恶霸小动物欺负后，用智慧展开了一场啼笑皆非的复仇。'
            '本片由 Blender 基金会制作，以 CC 署名 3.0 协议开放版权，是开源动画的代表作。',
      ),
      playSources: [
        PlaySource(
          name: 'HLS 流媒体',
          episodes: [
            Episode(name: '正片', url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8'),
          ],
        ),
        PlaySource(
          name: 'MP4 高清',
          episodes: [
            Episode(name: '正片', url: '$_base/BigBuckBunny.mp4'),
          ],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-sintel',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'Sintel',
        poster: '$_base/images/Sintel.jpg',
        remarks: 'HD · 中字',
        year: '2010',
        area: '荷兰',
        typeName: '奇幻动画',
        actor: 'Blender Foundation',
        director: 'Colin Levy',
        score: '8.1',
        description:
            '少女 Sintel 收养了一条受伤的小龙，在失去它后踏上跨越雪原与荒漠的寻龙之旅。'
            'Blender 基金会出品的开源奇幻动画短片，画面与配乐广受好评，采用 CC 协议开放授权。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/Sintel.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-elephants-dream',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'Elephants Dream',
        poster: '$_base/images/ElephantsDream.jpg',
        remarks: 'HD',
        year: '2006',
        area: '荷兰',
        typeName: '科幻动画',
        actor: 'Blender Foundation',
        director: 'Bassam Kurdali',
        score: '7.8',
        description:
            '两个男人在一台庞大而诡异的机器内部漫游，探索现实与幻觉的边界。'
            '这是世界上第一部完全使用开源软件制作并开放版权的动画电影。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/ElephantsDream.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-tears-of-steel',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'Tears of Steel',
        poster: '$_base/images/TearsOfSteel.jpg',
        remarks: 'HD · 真人特效',
        year: '2012',
        area: '荷兰',
        typeName: '科幻短片',
        actor: 'Derek de Lint',
        director: 'Ian Hubert',
        score: '7.6',
        description:
            '未来阿姆斯特丹，一群科研人员试图通过重现一段记忆来阻止失控机器人的威胁。'
            'Blender 基金会出品的真人实拍 + 视觉特效开放电影，展示了开源制作流程的工业级水准。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/TearsOfSteel.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-for-bigger-blazes',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'For Bigger Blazes',
        poster: '$_base/images/ForBiggerBlazes.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '精彩短片',
        actor: 'Google',
        director: 'Google',
        score: '7.1',
        description: 'Google 公开示例短片，用于演示大屏流媒体播放效果，画面明亮、节奏紧凑。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/ForBiggerBlazes.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-for-bigger-escapes',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'For Bigger Escapes',
        poster: '$_base/images/ForBiggerEscapes.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '精彩短片',
        actor: 'Google',
        director: 'Google',
        score: '6.9',
        description: 'Google 公开示例短片，适合用来测试不同设备的解码性能与自适应码率播放。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/ForBiggerEscapes.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-for-bigger-fun',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'For Bigger Fun',
        poster: '$_base/images/ForBiggerFun.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '精彩短片',
        actor: 'Google',
        director: 'Google',
        score: '6.8',
        description: 'Google 公开示例短片，轻快幽默，适合演示与体验播放器基础功能。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/ForBiggerFun.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-for-bigger-joyrides',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'For Bigger Joyrides',
        poster: '$_base/images/ForBiggerJoyrides.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '精彩短片',
        actor: 'Google',
        director: 'Google',
        score: '6.7',
        description: 'Google 公开示例短片，画面色彩丰富，可用于验证播放器色彩与音画同步。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/ForBiggerJoyrides.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-for-bigger-meltdowns',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'For Bigger Meltdowns',
        poster: '$_base/images/ForBiggerMeltdowns.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '精彩短片',
        actor: 'Google',
        director: 'Google',
        score: '6.6',
        description: 'Google 公开示例短片，用于演示播放器的清晰度与播放控制。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/ForBiggerMeltdowns.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-subaru-outback',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'Subaru Outback: On Street And Dirt',
        poster: '$_base/images/SubaruOutbackOnStreetAndDirt.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '汽车生活',
        actor: 'Subaru',
        director: 'Subaru',
        score: '7.3',
        description: '斯巴鲁 Outback 公路与越野驾驶展示短片，公开示例素材。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [
            Episode(name: '正片', url: '$_base/SubaruOutbackOnStreetAndDirt.mp4'),
          ],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-volkswagen-gti',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'Volkswagen GTI Review',
        poster: '$_base/images/VolkswagenGTIReview.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '汽车生活',
        actor: 'Volkswagen',
        director: 'Volkswagen',
        score: '7.2',
        description: '大众 GTI 试驾评测短片，公开示例素材，适合演示横屏播放。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [
            Episode(name: '正片', url: '$_base/VolkswagenGTIReview.mp4'),
          ],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-bullrun',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'We Are Going On Bullrun',
        poster: '$_base/images/WeAreGoingOnBullrun.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '汽车生活',
        actor: 'Google',
        director: 'Google',
        score: '6.9',
        description: '车队公路旅行短片，公开示例素材，适合体验多片源切换。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [Episode(name: '正片', url: '$_base/WeAreGoingOnBullrun.mp4')],
        ),
      ],
    ),
    VideoDetail(
      item: VideoItem(
        id: 'demo-gt-grand',
        sourceId: SourceConfig.demoId,
        sourceName: '开放片库 · 内置',
        title: 'What Car Can You Get For A Grand',
        poster: '$_base/images/WhatCarCanYouGetForAGrand.jpg',
        remarks: 'HD',
        year: '2011',
        area: '美国',
        typeName: '汽车生活',
        actor: 'Google',
        director: 'Google',
        score: '6.8',
        description: '千元预算淘车短片，公开示例素材，轻松有趣。',
      ),
      playSources: [
        PlaySource(
          name: 'MP4 高清',
          episodes: [
            Episode(name: '正片', url: '$_base/WhatCarCanYouGetForAGrand.mp4'),
          ],
        ),
      ],
    ),
  ];

  static final Map<String, String> _categoryOf = {
    'demo-big-buck-bunny': '1',
    'demo-sintel': '1',
    'demo-elephants-dream': '1',
    'demo-tears-of-steel': '1',
    'demo-for-bigger-blazes': '2',
    'demo-for-bigger-escapes': '2',
    'demo-for-bigger-fun': '2',
    'demo-for-bigger-joyrides': '2',
    'demo-for-bigger-meltdowns': '2',
    'demo-subaru-outback': '3',
    'demo-volkswagen-gti': '3',
    'demo-bullrun': '3',
    'demo-gt-grand': '3',
  };

  VideoPage fetchPage({
    int page = 1,
    String? categoryId,
    String? keyword,
    int pageSize = 12,
  }) {
    final kw = keyword?.trim().toLowerCase();
    final filtered = _library.where((detail) {
      if (categoryId != null &&
          categoryId.isNotEmpty &&
          _categoryOf[detail.item.id] != categoryId) {
        return false;
      }
      if (kw != null && kw.isNotEmpty) {
        final haystack = [
          detail.item.title,
          detail.item.typeName ?? '',
          detail.item.description ?? '',
        ].join(' ').toLowerCase();
        if (!haystack.contains(kw)) return false;
      }
      return true;
    }).toList();

    final total = filtered.length;
    final pageCount = total == 0 ? 0 : (total / pageSize).ceil();
    final safePage = page < 1 ? 1 : page;
    final start = (safePage - 1) * pageSize;
    final items = start >= total
        ? const <VideoItem>[]
        : filtered.sublist(start, (start + pageSize).clamp(0, total)).map((d) => d.item).toList();

    return VideoPage(
      items: items,
      page: safePage,
      pageCount: pageCount,
      total: total,
    );
  }

  VideoDetail fetchDetail(String id) {
    for (final detail in _library) {
      if (detail.item.id == id) return detail;
    }
    throw const SourceException('内置片库中未找到该影片');
  }
}
