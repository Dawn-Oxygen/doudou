class TrendingBoard {
  const TrendingBoard({required this.hotWords, required this.risingWords});

  static const empty = TrendingBoard(hotWords: [], risingWords: []);

  final List<Map<String, dynamic>> hotWords;
  final List<Map<String, dynamic>> risingWords;
}
