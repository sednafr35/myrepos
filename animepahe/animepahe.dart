import 'package:mangayomi/bridge_lib.dart';
import 'dart:convert';

class AnimePaheSource extends MProvider {
  AnimePaheSource({required this.source});

  @override
  final MSource source;

  final Client client = Client();

  @override
  bool get supportsLatest => true;

  @override
  String? get baseUrl => 'https://animepahe.pw';

  @override
  Map<String, String> get headers => {
    'Referer': 'https://animepahe.pw/',
    'Accept': 'application/json, text/javascript, */*; q=0.01',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  bool _isCloudflareBlocked(dynamic res) {
    final resHeaders = (res.headers as Map?) ?? {};
    final cfMitigated = (resHeaders['cf-mitigated'] ?? resHeaders['Cf-Mitigated'] ?? '')
        .toString().trim().toLowerCase();
    if (cfMitigated == 'challenge') return true;
    if (res.statusCode == 403 || res.statusCode == 503) {
      final body = (res.body ?? '').toString().toLowerCase();
      return body.contains('cf-chl-bypass') ||
             body.contains('checking your browser') ||
             body.contains('ddos protection by cloudflare') ||
             body.contains('turnstile');
    }
    return false;
  }

  bool _isJson(String? body) {
    if (body == null) return false;
    final t = body.trim();
    if (t.isEmpty) return false;
    return t.startsWith('{') || t.startsWith('[');
  }

  String _extractJson(String? body) {
    if (body == null) return '';
    if (_isJson(body)) return body.trim();
    final pre = RegExp(r'<pre[^>]*>([\s\S]*?)</pre>', caseSensitive: false).firstMatch(body);
    if (pre != null && _isJson(pre.group(1))) return pre.group(1)!.trim();
    final j = RegExp(r'\{[\s\S]*"data"[\s\S]*\}').firstMatch(body);
    if (j != null) return j.group(0)!.trim();
    return body;
  }

  String _fixImageUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    url = url
        .replaceAll('i.animepahe.pw', 'animepahe.pw')
        .replaceAll('i.animepahe.com', 'animepahe.pw')
        .replaceAll('i.animepahe.ru', 'animepahe.pw');
    if (url.startsWith('http')) return url;
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('/')) return 'https://animepahe.pw$url';
    return 'https://animepahe.pw/$url';
  }

  String _safeText(dynamic element) {
    if (element == null) return '';
    try { return (element.text ?? '').toString().trim(); } catch (e) { return ''; }
  }

  String _safeAttr(dynamic element, String attr) {
    if (element == null) return '';
    try { return (element.attr(attr) ?? '').toString().trim(); } catch (e) { return ''; }
  }

  Future<String> _fetchWithBypass(String url, {bool expectJson = true}) async {
    const maxAttempts = 3;
    String lastBody = '';
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final res = await client.get(Uri.parse(url), headers: headers);
        final body = (res.body ?? '').toString();
        if (res.statusCode == 200 && (!expectJson || _isJson(body))) return body;
        lastBody = body;
        if (!_isCloudflareBlocked(res)) return body;

        await evaluateJavascriptViaWebview('https://animepahe.pw/', headers, [], time: 30);

        final res2 = await client.get(Uri.parse(url), headers: headers);
        final body2 = (res2.body ?? '').toString();
        if (res2.statusCode == 200 && (!expectJson || _isJson(body2))) return body2;
        lastBody = body2;

        final wv = await evaluateJavascriptViaWebview(url, headers, [], time: 30);
        final json = _extractJson(wv);
        if (!expectJson || _isJson(json)) return json;
        lastBody = wv ?? '';
      } catch (e) {
        print('DEBUG _fetchWithBypass error (attempt $attempt): $e');
      }
    }
    return lastBody;
  }

  List<Map<String, String>> _extractKwikServers(String html) {
    final servers = <Map<String, String>>[];
    final seen = <String>[];
    String remaining = html;
    final srcPattern = r'''data-src\s*=\s*"([^"]*kwik[^"]*)"''';
    bool running = true;
    while (running && remaining.isNotEmpty) {
      final src = regExp(remaining, srcPattern, '', 1, 1);
      if (src.isEmpty) {
        running = false;
      } else {
        final tagStart = remaining.indexOf('data-src="$src"');
        if (tagStart < 0) {
          running = false;
        } else {
          var tagBegin = tagStart;
          while (tagBegin > 0 && remaining[tagBegin] != '<') tagBegin--;
          final tagEnd = remaining.indexOf('>', tagStart);
          if (tagEnd < 0) {
            running = false;
          } else {
            final fullTag = remaining.substring(tagBegin, tagEnd + 1);
            final cleanSrc = regExp(src, r'kwik\.(si|yt|cx|pm)', 'kwik.cx', 0, 0);
            if (!seen.contains(cleanSrc)) {
              seen.add(cleanSrc);
              servers.add({
                'url': cleanSrc,
                'fansub': regExp(fullTag, r'''data-fansub\s*=\s*"([^"]*)"''', '', 1, 1),
                'resolution': regExp(fullTag, r'''data-resolution\s*=\s*"([^"]*)"''', '', 1, 1),
                'audio': regExp(fullTag, r'''data-audio\s*=\s*"([^"]*)"''', '', 1, 1),
              });
            }
            remaining = remaining.substring(tagEnd + 1);
          }
        }
      }
    }
    print('DEBUG _extractKwikServers found: ${servers.length} servers');
    return servers;
  }

  @override
  Future<MPages> getPopular(int page) async => getLatestUpdates(page);

  @override
  Future<MPages> getLatestUpdates(int page) async {
    try {
      final url = 'https://animepahe.pw/api?m=airing&page=$page';
      final body = await _fetchWithBypass(url, expectJson: true);
      if (!_isJson(body)) return MPages([], false);
      final data = jsonDecode(body);
      final list = <MManga>[];
      final items = data['data'];
      if (items is List) {
        for (final item in items) {
          final session = item['anime_session']?.toString() ?? '';
          if (session.isEmpty) continue;
          list.add(MManga(
            name: item['anime_title']?.toString() ?? '',
            link: 'https://animepahe.pw/anime/$session',
            imageUrl: _fixImageUrl(item['snapshot']?.toString()),
          ));
        }
      }
      return MPages(list, data['next_page_url'] != null);
    } catch (e) {
      return MPages([], false);
    }
  }

  @override
  Future<MPages> search(String query, int page, FilterList filterList) async {
    try {
      final q = Uri.encodeQueryComponent(query);
      final url = 'https://animepahe.pw/api?m=search&q=$q&page=$page';
      final body = await _fetchWithBypass(url, expectJson: true);
      if (!_isJson(body)) return MPages([], false);
      final data = jsonDecode(body);
      final list = <MManga>[];
      final items = data['data'];
      if (items is List) {
        for (final item in items) {
          final session = item['session']?.toString() ?? '';
          if (session.isEmpty) continue;
          final title = item['title']?.toString() ?? '';
          final year = item['year']?.toString() ?? '?';
          print('DEBUG search poster raw: ${item['poster']}');
          list.add(MManga(
            name: '$title ($year)',
            link: 'https://animepahe.pw/anime/$session',
            imageUrl: _fixImageUrl(item['poster']?.toString()),
          ));
        }
      }
      return MPages(list, false);
    } catch (e) {
      return MPages([], false);
    }
  }

  @override
  Future<MManga> getDetail(String url) async {
    try {
      print('DEBUG getDetail url: $url');
      final html = await _fetchWithBypass(url, expectJson: false);
      if (html == null || html.isEmpty) {
        print('DEBUG getDetail: html empty or null');
        return MManga(name: 'Error', link: url);
      }
      final doc = parseHtml(html);
      if (doc == null) {
        print('DEBUG getDetail: parseHtml returned null');
        return MManga(name: 'Error', link: url);
      }

      String name = 'Unknown';
      final titleEl = doc.selectFirst('h1') ?? doc.selectFirst('span.title');
      if (titleEl != null) {
        final text = _safeText(titleEl);
        if (text.isNotEmpty) name = text;
      }

      String imageUrl = '';
      final ogImg = doc.selectFirst('meta[property="og:image"]');
      if (ogImg != null) {
        final ogContent = _safeAttr(ogImg, 'content');
        print('DEBUG getDetail og:image raw: $ogContent');
        imageUrl = _fixImageUrl(ogContent);
      }
      if (imageUrl.isEmpty) {
        final imgEl = doc.selectFirst('img.img-responsive') ??
            doc.selectFirst('div.anime-poster a img') ??
            doc.selectFirst('div.poster img') ??
            doc.selectFirst('img[src*="animepahe"]');
        if (imgEl != null) {
          final src = _safeAttr(imgEl, 'src');
          final dataSrc = _safeAttr(imgEl, 'data-src');
          print('DEBUG getDetail img src: $src, data-src: $dataSrc');
          imageUrl = _fixImageUrl(src.isNotEmpty ? src : dataSrc);
        }
      }
      print('DEBUG getDetail name: $name');
      print('DEBUG getDetail imageUrl: $imageUrl');

      final description = _safeText(doc.selectFirst('div.anime-synopsis'));
      final genres = <String>[];
      for (final a in doc.select('div.anime-genre ul li a')) {
        final t = _safeText(a);
        if (t.isNotEmpty) genres.add(t);
      }

      final chapters = <MChapter>[];
      final uri = Uri.parse(url);
      final pathParts = uri.pathSegments;
      String animeSession = '';
      if (pathParts.length >= 2 && pathParts[0] == 'anime') {
        animeSession = pathParts[1];
      }
      if (animeSession.isEmpty) {
        final parts = url.split('/anime/');
        animeSession = parts.length > 1 ? parts[1].split('/').first : '';
      }
      print('DEBUG animeSession: $animeSession');

      if (animeSession.isNotEmpty) {
        int page = 1;
        int lastPage = 1;
        bool keepGoing = true;
        while (keepGoing && page <= 20) {
          final epUrl = 'https://animepahe.pw/api?m=release&id=$animeSession&sort=episode_asc&page=$page';
          print('DEBUG epUrl: $epUrl');
          final epBody = await _fetchWithBypass(epUrl, expectJson: true);
          print('DEBUG epBody length: ${epBody.length}');
          print('DEBUG epBody preview: ${epBody.substring(0, epBody.length > 300 ? 300 : epBody.length)}');
          if (!_isJson(epBody)) {
            print('DEBUG epBody is not JSON');
            keepGoing = false;
          } else {
            final epData = jsonDecode(epBody);
            lastPage = epData['last_page'] ?? 1;
            final items = epData['data'];
            print('DEBUG epData lastPage: $lastPage, items count: ${items is List ? items.length : 0}');
            if (items is List) {
              for (final ep in items) {
                final session = ep['session']?.toString() ?? '';
                if (session.isNotEmpty) {
                  final epNum = ep['episode']?.toString() ?? '';
                  String upload = '';
                  final dt = DateTime.tryParse(ep['created_at']?.toString() ?? '');
                  if (dt != null) upload = dt.millisecondsSinceEpoch.toString();
                  chapters.add(MChapter(
                    name: 'Episode $epNum',
                    url: 'https://animepahe.pw/play/$animeSession/$session',
                    dateUpload: upload,
                  ));
                }
              }
            }
            page++;
            if (page > lastPage) keepGoing = false;
          }
        }
        chapters.sort((a, b) {
          final na = int.tryParse((a.name ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          final nb = int.tryParse((b.name ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          return nb.compareTo(na);
        });
      } else {
        print('DEBUG animeSession is empty, skipping episodes');
      }
      print('DEBUG chapters count: ${chapters.length}');

      return MManga(
        name: name,
        link: url,
        imageUrl: imageUrl,
        description: description,
        genre: genres,
        chapters: chapters,
      );
    } catch (e) {
      print('DEBUG getDetail error: $e');
      return MManga(name: 'Error', link: url);
    }
  }

  
  @override
  Future<List<MVideo>> getVideoList(String url) async {
    try {
      print('DEBUG getVideoList url: $url');
      final html = await _fetchWithBypass(url, expectJson: false);
      if (html == null || html.isEmpty) {
        print('DEBUG getVideoList: html empty or null');
        return [];
      }
      print('DEBUG getVideoList html length: ${html.length}');

      final servers = _extractKwikServers(html);
      if (servers.isEmpty) {
        print('DEBUG getVideoList: no kwik servers found');
        return [];
      }

      print('DEBUG getVideoList servers: $servers');

      final videos = <MVideo>[];
      for (final server in servers) {
        try {
          print('DEBUG getVideoList fetching kwik: ${server['url']}');
          final kwikRes = await client.get(
            Uri.parse(server['url']!),
            headers: {'Referer': 'https://animepahe.pw/'},
          );
          print('DEBUG getVideoList kwik status: ${kwikRes.statusCode}');
          if (kwikRes.statusCode != 200) continue;

          final kwikBody = (kwikRes.body ?? '').toString();
          print('DEBUG getVideoList kwik body length: ${kwikBody.length}');

          
          final unpacked = unpackJsAndCombine(kwikBody);
          print('DEBUG getVideoList unpacked length: ${unpacked.length}');

          String hlsUrl = '';

          if (unpacked.isNotEmpty) {
            
            hlsUrl = regExp(unpacked, r'''source\s*=\s*["']([^"']+\.m3u8[^"']*)["']''', '', 1, 1);
            if (hlsUrl.isEmpty) {
              hlsUrl = regExp(unpacked, r'''(https?://[^\s'"<>]+\.m3u8[^\s'"<>]*)''', '', 1, 1);
            }
          }

          
          if (hlsUrl.isEmpty) {
            print('DEBUG getVideoList trying fallback regex on raw kwik body');
            
            hlsUrl = regExp(kwikBody, r'''source\s*=\s*["']([^"']+\.m3u8[^"']*)["']''', '', 1, 1);
            if (hlsUrl.isEmpty) {
              
              hlsUrl = regExp(kwikBody, r'''src\s*=\s*["']([^"']+\.m3u8[^"']*)["']''', '', 1, 1);
            }
            if (hlsUrl.isEmpty) {
              
              hlsUrl = regExp(kwikBody, r'''(https?://[^\s'"<>]+\.m3u8[^\s'"<>]*)''', '', 1, 1);
            }
            if (hlsUrl.isEmpty) {
              
              hlsUrl = regExp(kwikBody, r'''action\s*=\s*["']([^"']+\.m3u8[^"']*)["']''', '', 1, 1);
            }
            print('DEBUG getVideoList fallback hlsUrl: $hlsUrl');
          }

          if (hlsUrl.isNotEmpty) {
            hlsUrl = hlsUrl
                .replaceAll(RegExp(r'\\+$'), '')
                .replaceAll('/stream/', '/hls/')
                .replaceAll('uwu.m3u8', 'owo.m3u8');
            String quality = '';
            if ((server['resolution'] ?? '').isNotEmpty) quality += '${server['resolution']}p';
            quality += (server['audio'] == 'eng' || server['audio'] == 'dub') ? ' Dub' : ' Sub';
            final fansub = server['fansub'] ?? '';
            if (fansub.isNotEmpty && fansub != 'RAW') quality += ' [$fansub]';
            if (quality.isEmpty) quality = 'Server';
            videos.add(MVideo(
              hlsUrl, quality, hlsUrl,
              headers: {'Referer': 'https://kwik.cx/', 'Origin': 'https://kwik.cx'},
            ));
            print('DEBUG getVideoList added video: $quality -> $hlsUrl');
          } else {
            print('DEBUG getVideoList no hlsUrl found for ${server['url']}');
          }
        } catch (e) {
          print('DEBUG getVideoList error for server ${server['url']}: $e');
        }
      }
      print('DEBUG getVideoList final videos count: ${videos.length}');
      return videos;
    } catch (e) {
      print('DEBUG getVideoList error: $e');
      return [];
    }
  }

  @override
  Future<List<String>> getPageList(String url) async => [];
  @override
  Future<String> getHtmlContent(String name, String url) async => '';
  @override
  Future<String> cleanHtmlContent(String html) async => html;
  @override
  List<dynamic> getFilterList() => [];
  @override
  List<dynamic> getSourcePreferences() => [];
}

AnimePaheSource main(MSource source) {
  return AnimePaheSource(source: source);
}
