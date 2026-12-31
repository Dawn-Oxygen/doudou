import 'package:doudou/models/video_post.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _videoJson() => {
  'aweme_id': '7372484719360687401',
  'desc': '测试作品 #Flutter',
  'create_time': 1714000000,
  'author': {
    'sec_uid': 'MS4wLjABAAAA-test',
    'nickname': '测试作者',
    'avatar_thumb': {
      'url_list': ['https://example.com/avatar.jpg'],
    },
    'unique_id': 'tester',
    'custom_verify': '官方认证',
    'follower_count': 1200,
    'following_count': 12,
    'total_favorited': 3456,
    'aweme_count': 7,
  },
  'video': {
    'play_addr': {
      'url_list': ['https://example.com/video.mp4'],
    },
    'cover': {
      'url_list': ['https://example.com/cover.jpg'],
    },
    'duration': 15200,
  },
  'statistics': {
    'digg_count': 12800,
    'comment_count': 20,
    'share_count': 5,
    'collect_count': 8,
  },
  'music': {
    'id_str': 'music-1',
    'title': '测试原声',
    'author': '测试作者',
    'cover_large': {
      'url_list': ['https://example.com/music.jpg'],
    },
  },
  'text_extra': [
    {'hashtag_name': 'Flutter', 'hashtag_id': '1583473777833997'},
  ],
  'poi_info': {'poi_name': '杭州'},
};

void main() {
  group('抖音数据模型', () {
    test('解析作品、作者与音乐字段', () {
      final post = VideoPost.fromDouyin(_videoJson());

      expect(post.id, '7372484719360687401');
      expect(post.description, '测试作品 #Flutter');
      expect(post.author.nickname, '测试作者');
      expect(post.author.id, 'MS4wLjABAAAA-test');
      expect(post.author.verified, isTrue);
      expect(post.author.followerCount, 1200);
      expect(post.author.contentCount, 7);
      expect(post.videoUrl, 'https://example.com/video.mp4');
      expect(post.coverUrl, 'https://example.com/cover.jpg');
      expect(post.webUrl, 'https://www.douyin.com/video/7372484719360687401');
      expect(post.likeCount, 12800);
      expect(post.commentCount, 20);
      expect(post.collectCount, 8);
      expect(post.duration, const Duration(milliseconds: 15200));
      expect(post.musicId, 'music-1');
      expect(post.musicTitle, '测试原声');
      expect(post.musicCoverUrl, 'https://example.com/music.jpg');
      expect(post.tags, ['Flutter']);
      expect(post.hashtags.single.name, 'Flutter');
      expect(post.hashtags.single.id, '1583473777833997');
      expect(post.hashtags.single.isUsable, isTrue);
      expect(post.location, '杭州');
      expect(post.createdAt?.year, 2024);
      expect(post.hasPlayableMedia, isTrue);
      expect(post.isImagePost, isFalse);
    });

    test('解析 bit_rate 多档清晰度：映射档位、去重并按码率降序', () {
      final json = _videoJson();
      json['video'] = {
        'play_addr': {
          'url_list': ['https://example.com/video.mp4'],
        },
        'bit_rate': [
          {
            'gear_name': 'normal_540_0',
            'bit_rate': 600000,
            'play_addr': {
              'url_list': ['https://example.com/540.mp4'],
            },
          },
          {
            'gear_name': 'normal_1080_0',
            'bit_rate': 2400000,
            'play_addr': {
              'url_list': ['https://example.com/1080.mp4'],
            },
          },
          {
            'gear_name': 'normal_1080_1',
            'bit_rate': 1800000,
            'play_addr': {
              'url_list': ['https://example.com/1080-low.mp4'],
            },
          },
          {
            'gear_name': 'normal_720_0',
            'bit_rate': 1200000,
            'play_addr': {
              'url_list': ['https://example.com/720.mp4'],
            },
          },
        ],
      };

      final post = VideoPost.fromDouyin(json);
      expect(post.videoSources.map((source) => source.label).toList(), [
        '超清 1080P',
        '高清 720P',
        '标清 540P',
      ]);
      expect(post.videoSources.first.bitRate, 2400000);
      expect(post.videoSources.first.url, 'https://example.com/1080.mp4');

      // 缓存快照保留清晰度列表。
      final snapshot = VideoPost.fromSnapshot(post.toJson());
      expect(snapshot.videoSources.map((source) => source.label).toList(), [
        '超清 1080P',
        '高清 720P',
        '标清 540P',
      ]);
      expect(snapshot.videoSources[1].url, 'https://example.com/720.mp4');
    });

    test('优先使用可重新签发的播放接口地址', () {
      final json = _videoJson();
      json['video'] = {
        'play_addr': {
          'url_list': [
            'https://v26-web-prime.douyinvod.com/video/abc.mp4',
            'https://www.douyin.com/aweme/v1/play/?video_id=v0200&line=0',
          ],
        },
      };

      final post = VideoPost.fromDouyin(json);

      expect(
        post.videoUrl,
        'https://www.douyin.com/aweme/v1/play/?video_id=v0200&line=0',
      );
    });

    test('收集全部播放源并优先接口地址', () {
      final json = _videoJson();
      json['video'] = {
        'play_addr': {
          'url_list': [
            'https://v26-web-prime.douyinvod.com/video/abc.mp4',
            'https://www.douyin.com/aweme/v1/play/?video_id=v0200&line=0',
            'https://v26-web-prime.douyinvod.com/video/abc.mp4',
          ],
        },
        'play_addr_h264': {
          'url_list': ['https://v3-cold.douyinvod.com/video/h264.mp4'],
        },
        'bit_rate': [
          {
            'play_addr': {
              'url_list': ['https://v5-default.douyinvod.com/video/br.mp4'],
            },
          },
        ],
      };

      final post = VideoPost.fromDouyin(json);

      expect(post.playUrls.first, contains('/aweme/v1/play/'));
      expect(post.playUrls, hasLength(4));
      expect(post.playUrls.toSet(), hasLength(4));
      expect(post.videoUrl, post.playUrls.first);
    });

    test('作品快照序列化后可完整还原', () {
      final post = VideoPost.fromDouyin(_videoJson());
      final restored = VideoPost.fromSnapshot(post.toJson());

      expect(restored.id, post.id);
      expect(restored.description, post.description);
      expect(restored.author.nickname, post.author.nickname);
      expect(restored.author.verified, isTrue);
      expect(restored.videoUrl, post.videoUrl);
      expect(restored.playUrls, post.playUrls);
      expect(restored.coverUrl, post.coverUrl);
      expect(restored.webUrl, post.webUrl);
      expect(restored.likeCount, post.likeCount);
      expect(restored.duration, post.duration);
      expect(restored.tags, post.tags);
      expect(restored.hashtags.single.id, post.hashtags.single.id);
      expect(restored.hashtags.single.name, post.hashtags.single.name);
      expect(restored.location, post.location);
      expect(restored.musicTitle, post.musicTitle);
      expect(restored.createdAt, post.createdAt);
      expect(restored.isImagePost, isFalse);
    });

    test('点赞、收藏与关注状态只读接口字段且不写入本地快照', () {
      final json = _videoJson();
      json['user_digged'] = 1;
      json['collect_stat'] = 1;
      json['author'] = {
        ...Map<String, dynamic>.from(json['author'] as Map),
        'follow_status': 2,
      };

      final post = VideoPost.fromDouyin(json);
      expect(post.liked, isTrue);
      expect(post.saved, isTrue);
      expect(post.author.followStatus, 2);

      final snapshot = post.toJson();
      expect(snapshot.containsKey('liked'), isFalse);
      expect(snapshot.containsKey('saved'), isFalse);
      expect(
        (snapshot['author'] as Map<String, dynamic>).containsKey(
          'followStatus',
        ),
        isFalse,
      );
      final restored = VideoPost.fromSnapshot(snapshot);
      expect(restored.liked, isFalse);
      expect(restored.saved, isFalse);
      expect(restored.author.followStatus, 0);
    });

    test('图文作品使用 note 链接并保留图片列表', () {
      final post = VideoPost.fromDouyin({
        'aweme_id': '8888888888888888888',
        'desc': '图文',
        'author': {'sec_uid': 'author-1', 'nickname': '图文作者'},
        'images': [
          {
            'url_list': ['https://example.com/1.jpg'],
          },
          {
            'url_list': ['https://example.com/2.jpg'],
          },
        ],
        'statistics': {'digg_count': 1},
      });

      expect(post.isImagePost, isTrue);
      expect(post.images, [
        'https://example.com/1.jpg',
        'https://example.com/2.jpg',
      ]);
      expect(post.coverUrl, 'https://example.com/1.jpg');
      expect(post.webUrl, 'https://www.douyin.com/note/8888888888888888888');
      expect(post.hasPlayableMedia, isTrue);
    });

    test('tryParse 解包详情接口的 aweme_detail', () {
      final post = VideoPost.tryParse({'aweme_detail': _videoJson()});
      expect(post?.id, '7372484719360687401');
      expect(VideoPost.tryParse('not a map'), isNull);
    });

    test('解析评论和格式化工具', () {
      final comment = PostComment.fromDouyin({
        'cid': 'comment-1',
        'text': '写得很好',
        'digg_count': 32,
        'reply_comment_total': 4,
        'user': {
          'sec_uid': 'user-1',
          'nickname': '访客',
          'avatar_thumb': {
            'url_list': ['https://example.com/u.jpg'],
          },
        },
        'create_time': 1714000000,
      });
      expect(comment.id, 'comment-1');
      expect(comment.text, '写得很好');
      expect(comment.author.nickname, '访客');
      expect(comment.replyCount, 4);
      expect(comment.likeCount, 32);
      expect(comment.createdAt?.year, 2024);

      expect(formatCount(12800), '1.3万');
      expect(formatCount(236000), '24万');
      expect(formatCount(8289256244), '82.9亿');
      expect(formatDuration(const Duration(seconds: 75)), '01:15');
    });

    test('解析评论表情、图片与贴纸', () {
      final comment = PostComment.fromDouyin({
        'cid': 'comment-2',
        'text': '太好玩了[捂脸]',
        'digg_count': 1,
        'create_time': 1714000000,
        'ip_label': '浙江',
        'user': {'sec_uid': 'user-2', 'nickname': '表情用户'},
        'text_extra': [
          {
            'start': 4,
            'end': 8,
            'type': 4,
            'emoji': {
              'emoji_url': 'https://example.com/emoji.png',
              'emoji_text': '[捂脸]',
            },
          },
        ],
        'comment_image': {'image_url': 'https://example.com/comment.jpg'},
        'sticker': {
          'sticker_url': 'https://example.com/sticker.webp',
          'static_url': 'https://example.com/sticker.png',
        },
      });

      expect(comment.textExtra, hasLength(1));
      expect(comment.textExtra.single.isEmoji, isTrue);
      expect(
        comment.textExtra.single.emojiUrl,
        'https://example.com/emoji.png',
      );
      expect(comment.ipLabel, '浙江');
      expect(comment.imageUrl, 'https://example.com/comment.jpg');
      expect(comment.stickerUrl, 'https://example.com/sticker.webp');
      expect(comment.stickerStaticUrl, 'https://example.com/sticker.png');
    });

    test('兼容表情包贴纸的多种字段形状', () {
      final comment = PostComment.fromDouyin({
        'cid': 'comment-3',
        'text': '',
        'user': {'sec_uid': 'user-3', 'nickname': '贴纸用户'},
        'text_extra': [
          {
            'start': 0,
            'end': 4,
            'type': 4,
            'emoji': {
              'emoji_url': {
                'url_list': ['https://example.com/emoji-map.png'],
              },
              'emoji_text': '[贴贴]',
            },
          },
        ],
        'comment_image': {
          'sticker': {
            'sticker_url': {
              'url_list': ['https://example.com/nested.webp'],
            },
            'static_url': {
              'url_list': ['https://example.com/nested.png'],
            },
          },
        },
      });

      expect(comment.stickerUrl, 'https://example.com/nested.webp');
      expect(comment.stickerStaticUrl, 'https://example.com/nested.png');
      expect(
        comment.textExtra.single.emojiUrl,
        'https://example.com/emoji-map.png',
      );
    });

    test('解析音乐详情', () {
      final music = MusicInfo.fromDouyin({
        'id_str': 'm-1',
        'title': '原声带',
        'author': '歌手',
        'cover_large': {
          'url_list': ['https://example.com/m.jpg'],
        },
        'duration': 45000,
        'user_count': 2300,
        'is_original': true,
      });
      expect(music.id, 'm-1');
      expect(music.title, '原声带');
      expect(music.author, '歌手');
      expect(music.contentCount, 2300);
      expect(music.isOriginal, isTrue);
      expect(music.webUrl, 'https://www.douyin.com/music/m-1');
    });
  });

  group('aweme_type', () {
    test('解析真实 aweme_type，缺省时按图文/视频兜底', () {
      final post = VideoPost.fromDouyin({..._videoJson(), 'aweme_type': 61});
      expect(post.awemeType, 61);
      expect(post.collectAwemeType, 61);
      expect(post.toJson()['awemeType'], 61);
      expect(VideoPost.fromSnapshot(post.toJson()).awemeType, 61);

      final fallback = VideoPost.fromDouyin(_videoJson());
      expect(fallback.awemeType, 0);
      expect(fallback.collectAwemeType, 0);

      final image = VideoPost.fromDouyin({
        ..._videoJson(),
        'aweme_type': 68,
        'images': [
          {
            'url_list': ['https://example.com/1.jpg'],
          },
        ],
      });
      expect(image.collectAwemeType, 68);
    });
  });

  group('封面尺寸', () {
    test('解析视频与首图尺寸，用于瀑布流卡片比例并随快照保存', () {
      final video = VideoPost.fromDouyin({
        ..._videoJson(),
        'video': {
          ...(_videoJson()['video'] as Map<String, dynamic>),
          'width': 1080,
          'height': 1920,
        },
      });
      expect(video.coverWidth, 1080);
      expect(video.coverHeight, 1920);
      expect(video.coverAspectRatio, closeTo(1080 / 1920, .001));
      expect(video.toJson()['coverWidth'], 1080);
      expect(video.toJson()['coverHeight'], 1920);
      expect(VideoPost.fromSnapshot(video.toJson()).coverWidth, 1080);

      final image = VideoPost.fromDouyin({
        ..._videoJson(),
        'aweme_type': 68,
        'video': {'duration': 0},
        'images': [
          {
            'url_list': ['https://example.com/1.jpg'],
            'width': 1080,
            'height': 1440,
          },
        ],
      });
      expect(image.coverWidth, 1080);
      expect(image.coverHeight, 1440);
      expect(image.coverAspectRatio, closeTo(.75, .001));

      const fallback = VideoPost(
        id: 'x',
        description: '',
        author: VideoAuthor(id: 'a', nickname: 'n', avatarUrl: ''),
        coverUrl: '',
        videoUrl: '',
        webUrl: '',
        likeCount: 0,
        commentCount: 0,
        shareCount: 0,
        collectCount: 0,
        duration: Duration.zero,
      );
      expect(fallback.coverAspectRatio, .75);
    });
  });
}
