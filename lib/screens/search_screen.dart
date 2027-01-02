import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/danmaku.dart';
import '../models/live_room.dart';
import '../models/topic_info.dart';
import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/login_sheet.dart';
import '../widgets/ui_kit.dart';
import 'author_screen.dart';
import 'hot_board_screen.dart';
import 'live_room_screen.dart';
import 'music_screen.dart';
import 'remote_posts_screen.dart';
import 'settings_screen.dart';
import 'topic_screen.dart';

Future<void> showSearchScreen(
  BuildContext context, {
  String initialQuery = '',
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SearchScreen(initialQuery: initialQuery),
    ),
  );
}

Future<void> _openWebSearch(String keyword) async {
  final uri = Uri.parse(
    'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}',
  );
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

Future<void> _openDouyinVerification(
  BuildContext context,
  String keyword,
) async {
  final searchUrl =
      'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}';
  final controller = AppScope.of(context);
  if (controller.api.pageBridgeAvailable) {
    // 在签名写请求使用的同一个抖音窗口里过滑块，Cookie 与安全密钥一致才真正解除风控。
    final opened = await controller.openDouyinWindow(url: searchUrl);
    if (opened) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已置前抖音窗口，请在窗口内完成滑块验证后直接重试搜索')),
        );
      }
      return;
    }
  }
  await _openWebSearch(keyword);
}

/// 搜索被抖音风控拦截时的兜底动作：去网页完成人机验证，或重新登录。
List<Widget> _searchRecoveryActions(
  BuildContext context,
  String keyword, {
  VoidCallback? onBrowseTrending,
}) => [
  FilledButton.tonalIcon(
    onPressed: () => unawaited(_openDouyinVerification(context, keyword)),
    icon: const Icon(Icons.public_rounded),
    label: Text(
      AppScope.of(context).api.pageBridgeAvailable ? '去抖音窗口验证' : '去抖音网页验证',
    ),
  ),
  TextButton.icon(
    onPressed: () => showLoginSheet(context),
    icon: const Icon(Icons.login_rounded),
    label: const Text('重新登录'),
  ),
  if (onBrowseTrending != null)
    TextButton.icon(
      onPressed: onBrowseTrending,
      icon: const Icon(Icons.local_fire_department_rounded),
      label: const Text('浏览热榜'),
    ),
];

enum SearchChannel {
  comprehensive('综合', Icons.auto_awesome_rounded),
  video('视频', Icons.play_circle_outline_rounded),
  user('用户', Icons.person_search_rounded),
  live('直播', Icons.live_tv_rounded),
  music('音乐', Icons.music_note_rounded),
  mix('合集', Icons.video_collection_rounded),
  topic('话题', Icons.tag_rounded);

  const SearchChannel(this.label, this.icon);

  final String label;
  final IconData icon;
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _input;
  late final TabController _channelTabs;
  late String _query;
  bool _submitted = false;
  int _sortType = 0;
  int _publishTime = 0;
  SearchChannel _channel = SearchChannel.comprehensive;

  /// 搜索翻页票据：服务端要求后续页原样带回 search_id / backtrace。
  String _searchId = '';
  String _searchBacktrace = '';

  /// 输入联想词；用 [Timer] 做防抖，避免每敲一个字都请求接口。
  List<SearchSuggestion> _suggests = const [];
  Timer? _suggestTimer;
  String _suggestFor = '';
  bool _loadingSuggest = false;

  bool get _filtersActive => _sortType != 0 || _publishTime != 0;

  bool _trendingRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_trendingRequested) return;
    _trendingRequested = true;
    // 搜索空态的热榜词条来自热榜接口，进入搜索页时异步预热一次。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(AppScope.of(context).loadTrending().catchError((Object _) {}));
    });
  }

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery.trim();
    _submitted = _query.isNotEmpty;
    _input = TextEditingController(text: _query);
    _input.addListener(_onInputChanged);
    _channelTabs = TabController(
      length: SearchChannel.values.length,
      vsync: this,
    );
    if (_submitted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(AppScope.of(context).rememberSearch(_query));
      });
    }
  }

  @override
  void dispose() {
    _suggestTimer?.cancel();
    _input.removeListener(_onInputChanged);
    _input.dispose();
    _channelTabs.dispose();
    super.dispose();
  }

  /// 输入变化时防抖 320ms 后拉取联想词。
  void _onInputChanged() {
    final text = _input.text.trim();
    _suggestTimer?.cancel();
    if (text.isEmpty || text == _query) {
      if (_suggests.isNotEmpty || _loadingSuggest) {
        setState(() {
          _suggests = const [];
          _loadingSuggest = false;
        });
      }
      return;
    }
    _suggestTimer = Timer(const Duration(milliseconds: 320), () {
      unawaited(_loadSuggestions(text));
    });
  }

  Future<void> _loadSuggestions(String keyword) async {
    if (!mounted) return;
    setState(() => _loadingSuggest = true);
    try {
      final result = await AppScope.of(context).api
          .fetchSearchSuggestions(keyword);
      if (!mounted || _input.text.trim() != keyword) return;
      setState(() {
        _suggests = result;
        _suggestFor = keyword;
        _loadingSuggest = false;
      });
    } catch (_) {
      // 联想词只是辅助，失败时静默降级为热搜与历史。
      if (!mounted) return;
      setState(() {
        _suggests = const [];
        _loadingSuggest = false;
      });
    }
  }

  void _runSearch(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    _suggestTimer?.cancel();
    _input.text = query;
    FocusScope.of(context).unfocus();
    setState(() {
      _query = query;
      _submitted = true;
      _suggests = const [];
      _searchId = '';
      _searchBacktrace = '';
    });
    unawaited(AppScope.of(context).rememberSearch(query));
  }

  void _onChannelChanged(SearchChannel value) {
    if (value == _channel) return;
    setState(() {
      _channel = value;
      _searchId = '';
      _searchBacktrace = '';
    });
  }

  void _reset() {
    _suggestTimer?.cancel();
    _input.clear();
    _channelTabs.index = 0;
    setState(() {
      _query = '';
      _submitted = false;
      _suggests = const [];
      _channel = SearchChannel.comprehensive;
      _searchId = '';
      _searchBacktrace = '';
    });
  }

  void _resetFilters() {
    setState(() {
      _sortType = 0;
      _publishTime = 0;
      _searchId = '';
      _searchBacktrace = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final theme = Theme.of(context);
    final showFilters =
        _submitted &&
        (_channel == SearchChannel.comprehensive ||
            _channel == SearchChannel.video);
    // 抖音 Web 搜索对匿名请求会返回 2483（请先登录），所有频道都先要求登录。
    final needsLogin = !controller.hasCookie;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        titleSpacing: 4,
        title: SearchBar(
          controller: _input,
          hintText: '搜索抖音作品',
          autoFocus: !_submitted,
          textInputAction: TextInputAction.search,
          leading: const Icon(Icons.search_rounded),
          trailing: [
            if (_query.isNotEmpty)
              IconButton(
                onPressed: _reset,
                icon: const Icon(Icons.close_rounded),
                tooltip: '清空',
              ),
          ],
          onSubmitted: _runSearch,
        ),
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(
            _submitted ? (showFilters ? 102 : 50) : 0,
          ),
          child: !_submitted
              ? const SizedBox.shrink()
              : Column(
                  children: [
                    _ChannelBar(
                      controller: _channelTabs,
                      onChanged: _onChannelChanged,
                    ),
                    if (showFilters)
                      _SearchFilterBar(
                        sortType: _sortType,
                        publishTime: _publishTime,
                        onSortChanged: (value) => setState(() {
                          _sortType = value;
                          _searchId = '';
                          _searchBacktrace = '';
                        }),
                        onPublishTimeChanged: (value) => setState(() {
                          _publishTime = value;
                          _searchId = '';
                          _searchBacktrace = '';
                        }),
                        onReset: _filtersActive ? _resetFilters : null,
                      )
                    else
                      const SizedBox(height: 4),
                  ],
                ),
        ),
      ),
      body: !_submitted
          ? _SearchSuggestions(
              history: controller.searchHistory,
              trending: controller.trending,
              hasCookie: controller.hasCookie,
              suggests: _suggests,
              suggestFor: _suggestFor,
              loadingSuggest: _loadingSuggest,
              onSearch: _runSearch,
              onClearHistory: () => unawaited(controller.clearSearchHistory()),
              onRemoveHistory: (query) =>
                  unawaited(controller.removeSearchHistory(query)),
            )
          : needsLogin
          ? _LoginGate(query: _query)
          : _buildResults(controller, theme),
    );
  }

  Widget _buildResults(AppController controller, ThemeData theme) {
    switch (_channel) {
      case SearchChannel.comprehensive:
      case SearchChannel.video:
        return RemotePostsView(
          key: ValueKey('$_query|$_channel|$_sortType|$_publishTime'),
          loader: (controller, cursor) async {
            final page = await controller.api.searchVideos(
              _query,
              cursor: cursor,
              sortType: _sortType,
              publishTime: _publishTime,
              searchChannel: _channel == SearchChannel.video
                  ? 'aweme_video_web'
                  : 'aweme_general',
              searchId: _searchId,
              backtrace: _searchBacktrace,
            );
            _searchId = page.searchId;
            _searchBacktrace = page.backtrace;
            return page;
          },
          emptyText: _filtersActive
              ? '没有找到“$_query”相关作品\n试试调整排序或发布时间，或换个关键词'
              : '没有找到“$_query”相关作品\n换个关键词试试',
          icon: Icons.search_rounded,
          title: '搜索“$_query”',
          errorActions: _searchRecoveryActions(
            context,
            _query,
            onBrowseTrending: () => setState(() => _submitted = false),
          ),
        );
      case SearchChannel.user:
        return _UserSearchResults(
          key: ValueKey('user|$_query'),
          keyword: _query,
        );
      case SearchChannel.live:
        return _LiveSearchResults(
          key: ValueKey('live|$_query'),
          keyword: _query,
        );
      case SearchChannel.music:
        return _MusicSearchResults(
          key: ValueKey('music|$_query'),
          keyword: _query,
        );
      case SearchChannel.mix:
        return _MixSearchResults(
          key: ValueKey('mix|$_query'),
          keyword: _query,
        );
      case SearchChannel.topic:
        return _TopicSearchResults(
          key: ValueKey('topic|$_query'),
          keyword: _query,
        );
    }
  }
}

class _ChannelBar extends StatelessWidget {
  const _ChannelBar({required this.controller, required this.onChanged});

  final TabController controller;
  final ValueChanged<SearchChannel> onChanged;

  @override
  Widget build(BuildContext context) {
    return TabBar(
      key: const ValueKey('search_channel_tabs'),
      controller: controller,
      // 七个频道等宽排布在 320 宽下必然溢出，改为按内容自适应 + 横向滚动。
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      labelPadding: const EdgeInsets.symmetric(horizontal: 10),
      onTap: (index) => onChanged(SearchChannel.values[index]),
      tabs: [
        for (final channel in SearchChannel.values)
          Tab(
            key: ValueKey('search_channel_${channel.name}'),
            height: 46,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(channel.icon, size: 16),
                const SizedBox(width: 4),
                Text(channel.label),
              ],
            ),
          ),
      ],
    );
  }
}

class _SearchSuggestions extends StatelessWidget {
  const _SearchSuggestions({
    required this.history,
    required this.trending,
    required this.hasCookie,
    required this.onSearch,
    required this.onClearHistory,
    required this.onRemoveHistory,
    this.suggests = const [],
    this.suggestFor = '',
    this.loadingSuggest = false,
  });

  final List<String> history;
  final List<Map<String, dynamic>> trending;
  final bool hasCookie;
  final ValueChanged<String> onSearch;
  final VoidCallback onClearHistory;
  final ValueChanged<String> onRemoveHistory;
  final List<SearchSuggestion> suggests;
  final String suggestFor;
  final bool loadingSuggest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final words = [
      for (final item in trending)
        (item['word'] ?? item['title'] ?? '').toString().trim(),
    ].where((word) => word.isNotEmpty).take(10).toList(growable: false);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
      children: [
        FadeSlideIn(child: Text('搜索', style: theme.textTheme.displaySmall)),
        const SizedBox(height: 4),
        Text(
          '发现作品、创作者与正在直播的现场。',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        if (suggests.isNotEmpty) ...[
          SectionHeader(
            title: '猜你想搜',
            icon: Icons.auto_awesome_rounded,
            action: loadingSuggest
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          const SizedBox(height: 8),
          SurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final item in suggests)
                  ListTile(
                    leading: Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                    title: _HighlightedKeyword(
                      text: item.keyword,
                      highlight: suggestFor,
                    ),
                    trailing: Icon(
                      Icons.north_west_rounded,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                    onTap: () => onSearch(item.keyword),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 22),
        ],
        if (!hasCookie) ...[
          SurfaceCard(
            color: colors.secondaryContainer,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 20,
                  color: colors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '抖音搜索接口需要登录 Cookie 才能读取。登录后即可在抖抖内搜索作品、用户与直播；'
                    '未登录时也可以直接在抖音网页版搜索。',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(height: 1.5, color: colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        if (history.isNotEmpty) ...[
          SectionHeader(
            title: '最近搜索',
            icon: Icons.history_rounded,
            action: TextButton(
              onPressed: onClearHistory,
              child: const Text('清空'),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final query in history)
                InputChip(
                  key: ValueKey('search_history_$query'),
                  avatar: const Icon(Icons.history_rounded, size: 17),
                  label: Text(query),
                  onPressed: () => onSearch(query),
                  onDeleted: () => onRemoveHistory(query),
                  deleteButtonTooltipMessage: '删除这条搜索记录',
                ),
            ],
          ),
          const SizedBox(height: 22),
        ],
        if (words.isNotEmpty) ...[
          SectionHeader(
            title: '抖音热榜',
            icon: Icons.local_fire_department_rounded,
            action: TextButton(
              key: const ValueKey('search_hot_board'),
              onPressed: () => showHotBoardScreen(context),
              child: const Text('完整热榜'),
            ),
          ),
          const SizedBox(height: 10),
          SurfaceCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (var index = 0; index < words.length; index++)
                  InkWell(
                    onTap: () => onSearch(words[index]),
                    borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 26,
                            child: Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    color: index < 3
                                        ? colors.primary
                                        : colors.onSurfaceVariant,
                                  ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              words[index],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          Icon(
                            Icons.north_west_rounded,
                            size: 16,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ] else if (history.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 36),
            child: Column(
              children: [
                Icon(
                  Icons.search_rounded,
                  size: 46,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  '输入关键词，搜索抖音作品',
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 把用户已输入的部分加粗，便于在联想词里看出差异。
class _HighlightedKeyword extends StatelessWidget {
  const _HighlightedKeyword({required this.text, required this.highlight});

  final String text;
  final String highlight;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final matched = highlight.isEmpty ? '' : highlight;
    final index = matched.isEmpty ? -1 : text.indexOf(matched);
    if (index < 0) {
      return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
    }
    final strong = base.copyWith(fontWeight: FontWeight.w500);
    return Text.rich(
      TextSpan(
        children: [
          if (index > 0) TextSpan(text: text.substring(0, index)),
          TextSpan(text: matched, style: strong),
          if (index + matched.length < text.length)
            TextSpan(text: text.substring(index + matched.length)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _LoginGate extends StatelessWidget {
  const _LoginGate({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.manage_search_rounded,
      title: query.isEmpty ? '搜索需要登录' : '搜索“$query”需要登录',
      message: '抖音的搜索接口会对匿名请求返回登录校验。扫码或粘贴 Cookie 后即可在抖抖内直接搜索。',
      actions: [
        FilledButton.icon(
          onPressed: () => showLoginSheet(context),
          icon: const Icon(Icons.login_rounded),
          label: const Text('前往设置登录'),
        ),
        OutlinedButton.icon(
          onPressed: () => showSettingsScreen(context),
          icon: const Icon(Icons.settings_outlined),
          label: const Text('接口设置'),
        ),
      ],
    );
  }
}

class _UserSearchResults extends StatefulWidget {
  const _UserSearchResults({super.key, required this.keyword});

  final String keyword;

  @override
  State<_UserSearchResults> createState() => _UserSearchResultsState();
}

class _UserSearchResultsState extends State<_UserSearchResults> {
  final _scroll = ScrollController();
  final _users = <VideoAuthor>[];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  String _cursor = '0';
  String _searchId = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 400) _loadMore();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api
          .searchUsersPage(widget.keyword, cursor: '0');
      if (!mounted) return;
      setState(() {
        _users
          ..clear()
          ..addAll(page.items);
        _loading = false;
        _cursor = page.cursor ?? '';
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && _cursor.isNotEmpty;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '用户搜索失败，请稍后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _cursor.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api.searchUsersPage(
        widget.keyword,
        cursor: _cursor,
        searchId: _searchId,
      );
      if (!mounted) return;
      final known = _users.map((user) => user.id).toSet();
      final next = page.cursor ?? '';
      final advanced = next.isNotEmpty && next != _cursor;
      setState(() {
        _users.addAll(page.items.where((user) => known.add(user.id)));
        if (advanced) _cursor = next;
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && advanced;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingState(label: '正在搜索用户…');
    if (_error != null) {
      return ErrorState(
        message: _error!,
        onRetry: _load,
        actions: _searchRecoveryActions(context, widget.keyword),
      );
    }
    if (_users.isEmpty) {
      return EmptyState(
        icon: Icons.person_search_rounded,
        title: '没有找到相关用户',
        message: '换个关键词，或试试搜索作品与直播。',
      );
    }
    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      itemCount: _users.length + (_loadingMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index >= _users.length) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final user = _users[index];
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        return SurfaceCard(
          onTap: user.isUsable ? () => showAuthorScreen(context, user) : null,
          child: Row(
            children: [
              NetworkAvatar(url: user.avatarUrl, size: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            user.nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (user.verified) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.verified_rounded,
                            size: 15,
                            color: colors.primary,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      user.signature.isEmpty ? '抖音创作者' : user.signature,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        IconPill(
                          icon: Icons.people_alt_rounded,
                          label: '${formatCount(user.followerCount)} 粉丝',
                        ),
                        const SizedBox(width: 6),
                        IconPill(
                          icon: Icons.favorite_rounded,
                          label: formatCount(user.totalLikes),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        );
      },
    );
  }
}

class _LiveSearchResults extends StatefulWidget {
  const _LiveSearchResults({super.key, required this.keyword});

  final String keyword;

  @override
  State<_LiveSearchResults> createState() => _LiveSearchResultsState();
}

class _LiveSearchResultsState extends State<_LiveSearchResults> {
  final _scroll = ScrollController();
  List<LiveRoom> _rooms = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  String _cursor = '0';
  String _searchId = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 500) _loadMore();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api
          .searchLivePage(widget.keyword);
      if (!mounted) return;
      setState(() {
        _rooms = List.of(page.items);
        _loading = false;
        _cursor = page.cursor ?? '';
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && _cursor.isNotEmpty;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '直播搜索失败，请稍后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _cursor.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api
          .searchLivePage(widget.keyword, cursor: _cursor, searchId: _searchId);
      if (!mounted) return;
      final known = _rooms.map((room) => room.id).toSet();
      final next = page.cursor ?? '';
      final advanced = next.isNotEmpty && next != _cursor;
      setState(() {
        _rooms = [..._rooms, ...page.items.where((room) => known.add(room.id))];
        if (advanced) _cursor = next;
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && advanced;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingState(label: '正在搜索直播间…');
    if (_error != null) {
      return ErrorState(
        message: _error!,
        onRetry: _load,
        actions: _searchRecoveryActions(context, widget.keyword),
      );
    }
    if (_rooms.isEmpty) {
      return const EmptyState(
        icon: Icons.live_tv_rounded,
        title: '没有找到相关直播',
        message: '主播可能还没有开播，换个关键词试试。',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900
            ? 3
            : constraints.maxWidth >= 560
            ? 2
            : 1;
        return CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, _loadingMore ? 8 : 28),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 108,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final room = _rooms[index];
                  return SurfaceCard(
                    onTap: () => showLiveRoomScreen(context, room),
                    padding: EdgeInsets.zero,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 150,
                          height: double.infinity,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              PostCover(url: room.cover),
                              Positioned(
                                left: 8,
                                top: 8,
                                child: CoverBadge(
                                  icon: Icons.sensors_rounded,
                                  label: '直播中',
                                  color: AppTheme.like,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  room.title.isEmpty ? '直播间' : room.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  room.nickname.isEmpty
                                      ? '抖音主播'
                                      : room.nickname,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                                const SizedBox(height: 6),
                                IconPill(
                                  icon: Icons.person_rounded,
                                  label: '${formatCount(room.viewers)} 观看',
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }, childCount: _rooms.length),
              ),
            ),
            if (_loadingMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(bottom: 24),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _FilterOption {
  const _FilterOption(this.value, this.label);

  final int value;
  final String label;
}

class _MusicSearchResults extends StatefulWidget {
  const _MusicSearchResults({super.key, required this.keyword});

  final String keyword;

  @override
  State<_MusicSearchResults> createState() => _MusicSearchResultsState();
}

class _MusicSearchResultsState extends State<_MusicSearchResults> {
  final _scroll = ScrollController();
  List<MusicInfo> _musics = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  String _cursor = '0';
  String _searchId = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 500) _loadMore();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api
          .searchMusicPage(widget.keyword);
      if (!mounted) return;
      setState(() {
        _musics = List.of(page.items);
        _loading = false;
        _cursor = page.cursor ?? '';
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && _cursor.isNotEmpty;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '音乐搜索失败，请稍后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _cursor.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api
          .searchMusicPage(widget.keyword, cursor: _cursor, searchId: _searchId);
      if (!mounted) return;
      final known = _musics.map((music) => music.id).toSet();
      final next = page.cursor ?? '';
      final advanced = next.isNotEmpty && next != _cursor;
      setState(() {
        _musics = [
          ..._musics,
          ...page.items.where((music) => known.add(music.id)),
        ];
        if (advanced) _cursor = next;
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && advanced;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingState(label: '正在搜索音乐…');
    if (_error != null) {
      return ErrorState(
        message: _error!,
        onRetry: _load,
        actions: _searchRecoveryActions(context, widget.keyword),
      );
    }
    if (_musics.isEmpty) {
      return const EmptyState(
        icon: Icons.music_note_rounded,
        title: '没有找到相关音乐',
        message: '试试换一个歌名或歌词关键词。',
      );
    }
    return ListView.builder(
      key: const ValueKey('music_search_list'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      itemCount: _musics.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _musics.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final music = _musics[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SurfaceCard(
            onTap: () => showMusicScreen(
              context,
              musicId: music.id,
              fallbackTitle: music.title,
            ),
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  height: 56,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: music.coverUrl.isEmpty
                        ? ColoredBox(
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                            child: Icon(
                              Icons.music_note_rounded,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          )
                        : PostCover(url: music.coverUrl),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        music.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        music.author.isEmpty ? '未知音乐人' : music.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconPill(
                  icon: Icons.play_arrow_rounded,
                  label: '${formatCount(music.contentCount)} 次使用',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MixSearchResults extends StatefulWidget {
  const _MixSearchResults({super.key, required this.keyword});

  final String keyword;

  @override
  State<_MixSearchResults> createState() => _MixSearchResultsState();
}

class _MixSearchResultsState extends State<_MixSearchResults> {
  final _scroll = ScrollController();
  List<MixSummary> _mixes = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  String _cursor = '0';
  String _searchId = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 500) _loadMore();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api.searchMixPage(widget.keyword);
      if (!mounted) return;
      setState(() {
        _mixes = List.of(page.items);
        _loading = false;
        _cursor = page.cursor ?? '';
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && _cursor.isNotEmpty;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '合集搜索失败，请稍后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _cursor.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api
          .searchMixPage(widget.keyword, cursor: _cursor, searchId: _searchId);
      if (!mounted) return;
      final known = _mixes.map((mix) => mix.id).toSet();
      final next = page.cursor ?? '';
      final advanced = next.isNotEmpty && next != _cursor;
      setState(() {
        _mixes = [..._mixes, ...page.items.where((mix) => known.add(mix.id))];
        if (advanced) _cursor = next;
        _searchId = page.searchId;
        _hasMore = page.hasMore && page.items.isNotEmpty && advanced;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingState(label: '正在搜索合集…');
    if (_error != null) {
      return ErrorState(
        message: _error!,
        onRetry: _load,
        actions: _searchRecoveryActions(context, widget.keyword),
      );
    }
    if (_mixes.isEmpty) {
      return const EmptyState(
        icon: Icons.video_collection_rounded,
        title: '没有找到相关合集',
        message: '试试换一个关键词，或到综合频道查看相关作品。',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900
            ? 4
            : constraints.maxWidth >= 560
            ? 3
            : 2;
        return CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, _loadingMore ? 8 : 28),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 196,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final mix = _mixes[index];
                  return SurfaceCard(
                    onTap: () => _openMixPosts(context, mix),
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              PostCover(url: mix.coverUrl),
                              Positioned(
                                left: 8,
                                bottom: 8,
                                child: CoverBadge(
                                  icon: Icons.video_collection_rounded,
                                  label: '${formatCount(mix.postCount)} 集',
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                mix.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              if (mix.author != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  mix.author!.nickname,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }, childCount: _mixes.length),
              ),
            ),
            if (_loadingMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(bottom: 24),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  void _openMixPosts(BuildContext context, MixSummary mix) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _MixPostsScreen(mix: mix),
      ),
    );
  }
}

/// 合集内作品列表：按集数顺序播放合集作品。
class _MixPostsScreen extends StatelessWidget {
  const _MixPostsScreen({required this.mix});

  final MixSummary mix;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(mix.name)),
      body: RemotePostsView(
        loader: (controller, cursor) => controller.api.fetchMixPosts(
          mix.id,
          cursor: cursor,
        ),
        emptyText: '合集暂无作品，或接口尚未返回内容',
        icon: Icons.video_collection_rounded,
        title: mix.name,
      ),
    );
  }
}

class _TopicSearchResults extends StatefulWidget {
  const _TopicSearchResults({super.key, required this.keyword});

  final String keyword;

  @override
  State<_TopicSearchResults> createState() => _TopicSearchResultsState();
}

class _TopicSearchResultsState extends State<_TopicSearchResults> {
  final _scroll = ScrollController();
  final _topics = <TopicInfo>[];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  String _cursor = '0';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 400) _loadMore();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api
          .searchTopicsPage(widget.keyword, cursor: '0');
      if (!mounted) return;
      setState(() {
        _topics
          ..clear()
          ..addAll(page.items);
        _loading = false;
        _cursor = page.cursor ?? '';
        _hasMore = page.hasMore && page.items.isNotEmpty && _cursor.isNotEmpty;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '话题搜索失败，请稍后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _cursor.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api
          .searchTopicsPage(widget.keyword, cursor: _cursor);
      if (!mounted) return;
      final known = _topics.map((topic) => topic.id).toSet();
      final next = page.cursor ?? '';
      final advanced = next.isNotEmpty && next != _cursor;
      setState(() {
        _topics.addAll(page.items.where((topic) => known.add(topic.id)));
        if (advanced) _cursor = next;
        _hasMore = page.hasMore && page.items.isNotEmpty && advanced;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingState(label: '正在搜索话题…');
    if (_error != null) {
      return ErrorState(
        message: _error!,
        onRetry: _load,
        actions: _searchRecoveryActions(context, widget.keyword),
      );
    }
    if (_topics.isEmpty) {
      return const EmptyState(
        icon: Icons.tag_rounded,
        title: '没有找到相关话题',
        message: '换个关键词，或试试搜索作品、用户与直播。',
      );
    }
    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      itemCount: _topics.length + (_loadingMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index >= _topics.length) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final topic = _topics[index];
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        return SurfaceCard(
          onTap: () => showTopicScreen(
            context,
            topicId: topic.id,
            fallbackName: topic.name,
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: topic.coverUrl.isEmpty
                      ? ColoredBox(
                          color: colors.secondaryContainer,
                          child: Icon(
                            Icons.tag_rounded,
                            color: colors.onSecondaryContainer,
                          ),
                        )
                      : PostCover(url: topic.coverUrl),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '#${topic.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '抖音话题 · 查看话题作品',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        );
      },
    );
  }
}

class _SearchFilterBar extends StatelessWidget {
  const _SearchFilterBar({
    required this.sortType,
    required this.publishTime,
    required this.onSortChanged,
    required this.onPublishTimeChanged,
    required this.onReset,
  });

  static const _sortOptions = [
    _FilterOption(0, '综合'),
    _FilterOption(1, '最多点赞'),
    _FilterOption(2, '最新发布'),
  ];
  static const _publishTimeOptions = [
    _FilterOption(0, '不限'),
    _FilterOption(1, '一天内'),
    _FilterOption(7, '一周内'),
    _FilterOption(180, '半年内'),
  ];

  final int sortType;
  final int publishTime;
  final ValueChanged<int> onSortChanged;
  final ValueChanged<int> onPublishTimeChanged;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          _FilterChipButton(
            prefix: '排序',
            value: sortType,
            options: _sortOptions,
            active: sortType != 0,
            onSelected: onSortChanged,
          ),
          const SizedBox(width: 8),
          _FilterChipButton(
            prefix: '时间',
            value: publishTime,
            options: _publishTimeOptions,
            active: publishTime != 0,
            onSelected: onPublishTimeChanged,
          ),
          if (onReset != null) ...[
            const SizedBox(width: 2),
            TextButton.icon(
              onPressed: onReset,
              icon: const Icon(Icons.filter_alt_off_outlined, size: 17),
              label: const Text('重置'),
            ),
          ],
        ],
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.prefix,
    required this.value,
    required this.options,
    required this.active,
    required this.onSelected,
  });

  final String prefix;
  final int value;
  final List<_FilterOption> options;
  final bool active;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = options.firstWhere((option) => option.value == value).label;
    return MenuAnchor(
      menuChildren: [
        for (final option in options)
          MenuItemButton(
            onPressed: () => onSelected(option.value),
            leadingIcon: option.value == value
                ? Icon(Icons.check_rounded, color: colors.primary)
                : const SizedBox(width: 24),
            child: Text(option.label),
          ),
      ],
      builder: (context, controller, child) => FilterChip(
        selected: active,
        tooltip: '筛选$prefix',
        label: Text('$prefix · $label'),
        avatar: const Icon(Icons.arrow_drop_down_rounded, size: 18),
        onSelected: (_) =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}
