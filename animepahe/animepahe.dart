import 'package:mangayomi/bridge_lib.dart';
import 'dart:convert';

class AnimePaheSource extends MProvider {
  AnimePaheSource({required this.source});

  @override
  final MSource source;

  final Client client = Client();

  static const String _nativeUA =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';

  static const int _proxyPort = 18765;

  final Map<String, String> _manifestCache = {};
  bool _proxyAlive = true;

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

  // ✅ DÜZELTİLDİ: karmaşık interpolation kaldırıldı, + ile birleştirildi
  String _fixImageUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    String u = url;
    u = u.replaceAll('i.animepahe.pw', 'i.animepahe.ru');
    u = u.replaceAll('i.animepahe.com', 'i.animepahe.ru');
    if (u.startsWith('//')) u = 'https:' + u;
    if (!u.startsWith('http')) {
      final prefix = 'https://i.animepahe.ru';
      if (u.startsWith('/')) {
        u = prefix + u;
      } else {
        u = prefix + '/' + u;
      }
    }
    return u;
  }

  // ✅ DÜZELTİLDİ: yan yana string literal + iç içe string + ${func()} kaldırıldı
  String _proxyImage(String? rawUrl) {
    final fixed = _fixImageUrl(rawUrl);
    if (fixed.isEmpty) return '';
    if (!_proxyAlive) return fixed;
    final ref = 'https://animepahe.pw/';
    final encodedUrl = Uri.encodeComponent(fixed);
    final encodedRef = Uri.encodeComponent(ref);
    final portStr = _proxyPort.toString();
    final base = 'http://127.0.0.1:' + portStr + '/video?videoUrl=';
    return base + encodedUrl + '&referer=' + encodedRef;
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

  // ✅ DÜZELTİLDİ: ping URL + ile birleştirildi
  Future<bool> _isProxyAlive() async {
    try {
      final portStr = _proxyPort.toString();
      final pingUrl = 'http://127.0.0.1:' + portStr + '/ping';
      final ping = await client.get(
        Uri.parse(pingUrl),
      ).timeout(const Duration(seconds: 3));
      _proxyAlive = ping.statusCode == 200;
      print('DEBUG proxy ping: ' + ping.statusCode.toString() + ' alive=' + _proxyAlive.toString());
    } catch (e) {
      _proxyAlive = false;
      print('DEBUG proxy ping FAILED: $e');
    }
    return _proxyAlive;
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
    return servers;
  }

  String _e(int n, int a) {
    if (n < a) {
      final r = n % a;
      return r > 35 ? String.fromCharCode(r + 29) : r.toRadixString(36);
    }
    final r = n % a;
    return _e(n ~/ a, a) + (r > 35 ? String.fromCharCode(r + 29) : r.toRadixString(36));
  }

  (int, int)? _readInt(String code, int i) {
    final m = RegExp(r'^\d+').matchAsPrefix(code, i);
    if (m == null) return null;
    return (int.parse(m.group(0)!), m.end);
  }

  (String, int)? _readJsStringBounds(String code, int i) {
    if (i >= code.length || code[i] != "'") return null;
    int j = i + 1;
    while (j < code.length) {
      if (code[j] == r'\') {
        j += 2;
      } else if (code[j] == "'") {
        return (code.substring(i + 1, j), j + 1);
      } else {
        j++;
      }
    }
    return null;
  }

  String _decodeOne(String code, int start) {
    final rp = code.indexOf('return p}', start);
    if (rp < 0) return '';
    int j = rp + 'return p}'.length;
    while (j < code.length && (code[j] == ' ' || code[j] == '\n' || code[j] == '\r' || code[j] == '\t')) j++;
    if (j >= code.length || code[j] != '(') return '';
    j++;
    final pr = _readJsStringBounds(code, j);
    if (pr == null) return '';
    String p = pr.$1;
    j = pr.$2;
    while (j < code.length && code[j] != ',') j++;
    j++;
    final aEnd = code.indexOf(',', j);
    if (aEnd < 0) return '';
    final a = int.tryParse(code.substring(j, aEnd).trim()) ?? 0;
    j = aEnd + 1;
    final cEnd = code.indexOf(',', j);
    if (cEnd < 0) return '';
    final c = int.tryParse(code.substring(j, cEnd).trim()) ?? 0;
    j = cEnd + 1;
    final dr = _readJsStringBounds(code, j);
    if (dr == null) return '';
    final k = dr.$1.split('|');
    if (a == 0) return '';
    for (int i = c - 1; i >= 0; i--) {
      if (i >= k.length) continue;
      final val = k[i];
      if (val.isEmpty) continue;
      final key = _e(i, a);
      p = p.replaceAll(RegExp('\\b$key\\b'), val);
    }
    return p;
  }

  String _unpackAll(String code) {
    final parts = <String>[];
    int idx = 0;
    while (true) {
      final s = code.indexOf('eval(function(p,a,c,k,e,d)', idx);
      if (s < 0) break;
      final decoded = _decodeOne(code, s + 'eval(function(p,a,c,k,e,d)'.length);
      if (decoded.isNotEmpty) parts.add(decoded);
      idx = s + 10;
    }
    return parts.join();
  }

  @override
  Future<MPages> getPopular(int page) async => getLatestUpdates(page);

  @override
  Future<MPages> getLatestUpdates(int page) async {
    try {
      await _isProxyAlive();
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
            imageUrl: _proxyImage(item['snapshot']?.toString()),
          ));
        }
      }
      return MPages(list, data['next_page_url'] != null);
    } catch (e) {
      print('DEBUG getLatestUpdates error: $e');
      return MPages([], false);
    }
  }

  @override
  Future<MPages> search(String query, int page, FilterList filterList) async {
    try {
      await _isProxyAlive();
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
          list.add(MManga(
            name: '$title ($year)',
            link: 'https://animepahe.pw/anime/$session',
            imageUrl: _proxyImage(item['poster']?.toString()),
          ));
        }
      }
      return MPages(list, false);
    } catch (e) {
      print('DEBUG search error: $e');
      return MPages([], false);
    }
  }

  @override
  Future<MManga> getDetail(String url) async {
    try {
      await _isProxyAlive();
      final html = await _fetchWithBypass(url, expectJson: false);
      if (html == null || html.isEmpty) return MManga(name: 'Error', link: url);
      final doc = parseHtml(html);
      if (doc == null) return MManga(name: 'Error', link: url);

      String name = 'Unknown';
      final titleEl = doc.selectFirst('h1') ?? doc.selectFirst('span.title');
      if (titleEl != null) {
        final text = _safeText(titleEl);
        if (text.isNotEmpty) name = text;
      }

      String imageUrl = '';
      final ogImg = doc.selectFirst('meta[property="og:image"]');
      if (ogImg != null) imageUrl = _proxyImage(_safeAttr(ogImg, 'content'));
      if (imageUrl.isEmpty) {
        final imgEl = doc.selectFirst('img.img-responsive') ??
            doc.selectFirst('div.anime-poster a img') ??
            doc.selectFirst('div.poster img') ??
            doc.selectFirst('img[src*="animepahe"]');
        if (imgEl != null) {
          final src = _safeAttr(imgEl, 'src');
          final dataSrc = _safeAttr(imgEl, 'data-src');
          imageUrl = _proxyImage(src.isNotEmpty ? src : dataSrc);
        }
      }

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
      if (pathParts.length >= 2 && pathParts[0] == 'anime') animeSession = pathParts[1];
      if (animeSession.isEmpty) {
        final parts = url.split('/anime/');
        animeSession = parts.length > 1 ? parts[1].split('/').first : '';
      }

      if (animeSession.isNotEmpty) {
        int page = 1; int lastPage = 1; bool keepGoing = true;
        while (keepGoing && page <= 100) {
          final epUrl = 'https://animepahe.pw/api?m=release&id=$animeSession&sort=episode_asc&page=$page';
          final epBody = await _fetchWithBypass(epUrl, expectJson: true);
          if (!_isJson(epBody)) {
            keepGoing = false;
          } else {
            final epData = jsonDecode(epBody);
            lastPage = epData['last_page'] ?? 1;
            final items = epData['data'];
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
          final na = double.tryParse((a.name ?? '').replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
          final nb = double.tryParse((b.name ?? '').replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
          return nb.compareTo(na);
        });
      }

      return MManga(
        name: name, link: url, imageUrl: imageUrl,
        description: description, genre: genres, chapters: chapters,
      );
    } catch (e) {
      print('DEBUG getDetail error: $e');
      return MManga(name: 'Error', link: url);
    }
  }

  @override
  Future<List<MVideo>> getVideoList(String url) async {
    try {
      final html = await _fetchWithBypass(url, expectJson: false);
      if (html == null || html.isEmpty) return [];

      final servers = _extractKwikServers(html);
      if (servers.isEmpty) return [];

      final videos = <MVideo>[];
      int processed = 0;

      final proxyAlive = await _isProxyAlive();
      print('DEBUG getVideoList proxyAlive=' + proxyAlive.toString());

      final portStr = _proxyPort.toString();
      final videoBase = 'http://127.0.0.1:' + portStr + '/video?videoUrl=';

      for (final server in servers) {
        try {
          if (processed > 0) await Future.delayed(const Duration(milliseconds: 400));
          processed++;
          final kwikUrl = server['url']!;

          String hlsUrl = _manifestCache[kwikUrl] ?? '';
          bool fromCache = hlsUrl.isNotEmpty;

          if (!fromCache) {
            Response kwikRes = await client.get(
              Uri.parse(kwikUrl),
              headers: {'Referer': 'https://animepahe.pw/', 'User-Agent': _nativeUA},
            );
            if (kwikRes.statusCode == 429) {
              print('DEBUG 429 on $kwikUrl, retrying');
              await Future.delayed(const Duration(milliseconds: 1500));
              kwikRes = await client.get(
                Uri.parse(kwikUrl),
                headers: {'Referer': 'https://animepahe.pw/', 'User-Agent': _nativeUA},
              );
            }
            if (kwikRes.statusCode != 200) {
              print('DEBUG kwik skip status=' + kwikRes.statusCode.toString());
              continue;
            }
            final kwikBody = (kwikRes.body ?? '').toString();

            String search = unpackJsAndCombine(kwikBody);
            if (!search.contains('.m3u8')) search = _unpackAll(kwikBody);

            final m = RegExp(r'''https?://[^\s'"<>]+\.m3u8[^\s'"<>]*''').firstMatch(search);
            hlsUrl = m?.group(0) ?? '';
            if (!hlsUrl.startsWith('http') || !hlsUrl.contains('.m3u8') || hlsUrl.length > 600) continue;
            hlsUrl = hlsUrl
                .replaceAll(RegExp(r'\\+$'), '')
                .replaceAll('/stream/', '/hls/')
                .replaceAll('uwu.m3u8', 'owo.m3u8');
            _manifestCache[kwikUrl] = hlsUrl;
          }

          final videoHeaders = <String, String>{
            'User-Agent': _nativeUA,
            'Referer': 'https://kwik.cx/',
          };

          String quality = '';
          if ((server['resolution'] ?? '').isNotEmpty) quality += '${server['resolution']}p';
          quality += (server['audio'] == 'eng' || server['audio'] == 'dub') ? ' Dub' : ' Sub';
          final fansub = server['fansub'] ?? '';
          if (fansub.isNotEmpty && fansub != 'RAW') quality += ' [$fansub]';
          if (quality.isEmpty) quality = 'Server';

          String playUrl = hlsUrl;
          if (proxyAlive) {
            final encodedHls = Uri.encodeComponent(hlsUrl);
            playUrl = videoBase + encodedHls;
            print('DEBUG added: $quality via PROXY');
          } else {
            print('DEBUG added: $quality DIRECT (proxy dead)');
          }

          videos.add(MVideo(playUrl, quality, hlsUrl, headers: videoHeaders));
        } catch (e) {
          print('DEBUG getVideoList error for ${server['url']}: $e');
        }
      }
      print('DEBUG final videos count: ' + videos.length.toString());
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
