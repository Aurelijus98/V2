class Category {
  final String id, label, icon;
  const Category(this.id, this.label, this.icon);
}

const categories = [
  Category('secret', 'Secret', '🤫'), Category('history', 'History', '🏛'), Category('nature', 'Nature', '🌲'),
  Category('viewpoint', 'Viewpoint', '🌄'), Category('abandoned', 'Abandoned', '🏚'), Category('water', 'Water', '💧'),
  Category('urban', 'Urban', '🏙'), Category('other', 'Other', '📍'),
];
Category catOf(String? id) => categories.firstWhere((c) => c.id == id, orElse: () => categories.last);

class Spot {
  final String id, title, category, color, photo, photoM, thumb, createdAt;
  final int n, width, height;
  final double lat, lon;
  final String? description, author, takenAt, source;
  final bool approx, mine;
  int score, myVote, commentsCount;
  double? distance;

  Spot({required this.id, required this.n, required this.title, required this.category, required this.color, required this.photo,
      required this.photoM, required this.thumb, required this.createdAt, required this.width, required this.height, required this.lat,
      required this.lon, this.description, this.author, this.takenAt, this.source, this.approx = false, this.mine = false,
      this.score = 0, this.myVote = 0, this.commentsCount = 0, this.distance});

  /// [base] – santykiniams nuotraukų adresams (demo vietos: „seed/…webp“, API: „/uploads/…“).
  factory Spot.fromJson(Map<String, dynamic> j, Uri base) {
    String url(dynamic v) => v == null || '$v'.isEmpty ? '' : base.resolve('$v').toString();
    final photo = url(j['photo'] ?? j['image']);
    final photoM = url(j['photo_m'] ?? j['image_m']);
    return Spot(
      id: '${j['id']}', n: (j['n'] as num?)?.toInt() ?? 0, title: '${j['title'] ?? ''}', category: '${j['category'] ?? 'other'}',
      color: '${j['color'] ?? '#556677'}', photo: photo, photoM: photoM.isEmpty ? photo : photoM, thumb: url(j['thumb']).isEmpty ? photo : url(j['thumb']),
      createdAt: '${j['created_at'] ?? DateTime.now().toIso8601String()}', width: (j['width'] as num?)?.toInt() ?? 0,
      height: (j['height'] as num?)?.toInt() ?? 0, lat: (j['lat'] as num).toDouble(), lon: (j['lon'] as num).toDouble(),
      description: j['description'] as String?, author: j['author'] as String?, takenAt: j['taken_at'] as String?, source: j['source'] as String?,
      approx: j['approx'] == true, mine: j['mine'] == true, score: (j['score'] as num?)?.toInt() ?? 0, myVote: (j['my_vote'] as num?)?.toInt() ?? 0,
      commentsCount: (j['comments_count'] as num?)?.toInt() ?? 0, distance: (j['distance'] as num?)?.toDouble(),
    );
  }
}

extension SpotJson on Spot {
  /// Kopija telefone (išsaugotos vietos, demo režime pridėtos vietos)
  Map<String, dynamic> toJson() => {
        'id': id, 'n': n, 'title': title, 'category': category, 'color': color, 'photo': photo, 'photo_m': photoM, 'thumb': thumb,
        'created_at': createdAt, 'width': width, 'height': height, 'lat': lat, 'lon': lon, 'description': ?description, 'author': ?author,
        'taken_at': ?takenAt, 'source': ?source, 'approx': approx, 'mine': mine, 'score': score, 'comments_count': commentsCount,
      };
}

/// Explore → Groups: oficialios grupės pagal kategorijas (+ jų pokalbių kanalas)
class Group {
  final String category, channel, blurb;
  const Group(this.category, this.channel, this.blurb);
  Category get cat => catOf(category);
  /// Kanalo pavadinimas žmonėms: #secret
  String get tag => '#${channel.replaceFirst('topic-', '')}';
}

const groups = [
  Group('secret', 'topic-secret', 'Hidden corners, courtyards and passages most people walk past.'),
  Group('history', 'topic-history', 'Castles, ruins, old streets and the stories behind them.'),
  Group('nature', 'topic-nature', 'Forests, trails, meadows and wild places.'),
  Group('viewpoint', 'topic-viewpoints', 'Rooftops, hills and towers with the best views.'),
  Group('abandoned', 'topic-abandoned', 'Forgotten factories, manors and buildings. Look, do not break in.'),
  Group('water', 'topic-water', 'Lakes, rivers, springs, beaches and waterfalls.'),
  Group('urban', 'topic-urban', 'Street art, architecture and city life.'),
];

const catColors = {
  'secret': 0xFFB57BFF, 'history': 0xFFFFB454, 'nature': 0xFF5BD68A, 'viewpoint': 0xFF5AB8FF,
  'abandoned': 0xFFB0A59A, 'water': 0xFF4FD2E0, 'urban': 0xFFFF6FA5, 'other': 0xFF9AA7C4,
};

class Comment {
  final String id, body, author, createdAt;
  final bool mine;
  const Comment({required this.id, required this.body, required this.author, required this.createdAt, this.mine = false});
  factory Comment.fromJson(Map<String, dynamic> j) => Comment(id: '${j['id']}', body: '${j['body']}', author: '${j['author'] ?? 'Explorer'}',
      createdAt: '${j['created_at']}', mine: j['mine'] == true);
  Map<String, dynamic> toJson() => {'id': id, 'body': body, 'author': author, 'created_at': createdAt, 'mine': mine};
}

class FeedPage {
  final List<Spot> items;
  final String? next;
  const FeedPage(this.items, this.next);
}

enum Sort { foryou, hot, newest, top, near }

extension SortName on Sort {
  String get api => switch (this) { Sort.foryou => 'foryou', Sort.hot => 'hot', Sort.newest => 'new', Sort.top => 'top', Sort.near => 'near' };
  String get label => switch (this) { Sort.foryou => '✨ For you', Sort.hot => '🔥 Hot', Sort.newest => '🆕 New', Sort.top => '🏆 Top', Sort.near => '📍 Near me' };
}
