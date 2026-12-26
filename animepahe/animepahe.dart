import 'package:mangayomi/bridge_lib.dart';
import 'dart:convert';

class AnimePaheSource extends MProvider {
  AnimePaheSource({required this.source});

  @override
  final MSource source;

  final Client client = Client();

  // TÜM isteklerde (Client ve WebView) kullanılacak sabit User-Agent
  String get _userAgent => 'Mozilla/5.0 (Windows NT 10.0; Win64; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  @override
  bool get supportsLatest => true;

  @override
  String? get baseUrl => 'https://animepahe.pw';

  @override
  Map<String, String> get headers => {
    'User-Agent': _userAgent,
    'Referer': 'https://animepahe.pw/',
    'Accept': 'application/json, text/javascript, */*; q=0.01',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  /// TEST DOSYASINDAKİ MANTIKLA UYUMLU CLOUDFLARE TESPİTİ
  bool _isCloudflareBlocked(dynamic res) {
    // 1. Birincil ve en güvenilir kontrol: 'cf-mitigated: challenge' header'ı
    final headers = res.headers as Map? ?? {};
    final cfMitigated = (headers['cf-mitigated'] ?? headers['Cf-Mitigated'] ?? '')
        .toString()
        .trim()
        .toLowerCase();

    if (cfMitigated == 'challenge') {
      return true;
    }

    // 2. Fallback: Eğer header eksikse ama 403/503 dönüyorsa, body'de kesin challenge izi var mı?
    if (res.statusCode == 403 || res.statusCode == 503) {
      final body = res.body.toString().toLowerCase();
      return body.contains('cf-chl-bypass') || 
             body.contains('checking your browser') || 
             body.contains('ddos protection by cloudflare') ||
             body.contains('turnstile');
    }

    return false;
  }

  bool _isJson(String body) {
    final t = body.trim();
    if (t.isEmpty) return false;
    return t.startsWith('{') || t.startsWith('[');
  }

  /// GÜÇLENDİRİLMİŞ İSTEK METODU
  Future<String> _fetchWithBypass(String url, {bool expectJson = true}) async {
    try {
      // 1. Önce normal HTTP isteğini dene
      final res = await client.get(Uri.parse(url), headers: headers);
      
      // Eğer istek başarılıysa ve beklenen formattaysa doğrudan dön
      if (res.statusCode == 200 && (!expectJson || _isJson(res.body))) {
        return res.body;
      }

      // 2. Cloudflare engeli var mı? (Yeni, test dosyasına dayalı mantık)
      if (_isCloudflareBlocked(res)) {
        // WebView ile bypass dene (Zaman aşımı 20 saniye)
        String webViewBody = await evaluateJavascriptViaWebview(url, headers, [], time: 20);
        
        // 3. JSON bekliyorsak ama WebView HTML sarmalayıcılarla döndüyse, JSON'u ayıkla
        if (expectJson && !_isJson(webViewBody)) {
          // <pre> etiketi içinde JSON döndürme durumu
          final preMatch = RegExp(r'<pre[^>]*>([\s\S]*?)</pre>', caseSensitive: false).firstMatch(webViewBody);
          if (preMatch != null && _isJson(preMatch.group(1) ?? '')) {
            return preMatch.group(1)!.trim();
          }
          
          // "data" anahtarını içeren ilk geçerli JSON bloğunu yakala
          final jsonMatch = RegExp(r'\{[\s\S]*"data"[\s\S]*\}').firstMatch(webViewBody);
          if (jsonMatch != null) {
            return jsonMatch.group(0)!.trim();
          }
        }
        
        return webViewBody;
      }

      return res.body;
    } catch (e) {
      return '';
    }
  }

  // ... (getPopular, getLatestUpdates, search, getDetail metodları aynı kalır, 
  // sadece içlerindeki client.get ve evaluateJavascriptViaWebview karmaşık if/else'leri 
  // aşağıdaki gibi tek satır `await _fetchWithBypass(url, expectJson: true/false)` ile değiştirilir) ...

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
            imageUrl: item['snapshot']?.toString() ?? '',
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
          list.add(MManga(
            name: '${item['title']} (${item['year'] ?? '?'})',
            link: 'https://animepahe.pw/anime/$session',
            imageUrl: item['poster']?.toString() ?? '',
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
      final html = await _fetchWithBypass(url, expectJson: false);
      if (html.isEmpty) return MManga(name: 'Error', link: url);

      final doc = parseHtml(html);
      String name = doc.selectFirst('h1')?.text?.trim() ?? doc.selectFirst('span.title')?.text?.trim() ?? 'Unknown';
      String imageUrl = doc.selectFirst('img.img-responsive')?.attr('src') ?? doc.selectFirst('div.anime-poster a img')?.attr('data-src') ?? '';
      final description = doc.selectFirst('div.anime-synopsis')?.text?.trim() ?? '';

      final genres = <String>[];
      for (final a in doc.select('div.anime-genre ul li a')) {
        final t = a.text?.trim() ?? '';
        if (t.isNotEmpty) genres.add(t);
      }

      Status status = Status.unknown;
      final low = html.toLowerCase();
      if (low.contains('airing') || low.contains('ongoing')) status = Status.ongoing;
      else if (low.contains('finished') || low.contains('completed')) status = Status.completed;

      final chapters = <MChapter>[];
      final parts = url.split('/anime/');
      final animeSession = parts.length > 1 ? parts[1].split('/').first : '';
      
      if (animeSession.isNotEmpty) {
        int page = 1, lastPage = 1;
        do {
          final epUrl = 'https://animepahe.pw/api?m=release&id=$animeSession&sort=episode_asc&page=$page';
          final epBody = await _fetchWithBypass(epUrl, expectJson: true);
          
          if (!_isJson(epBody)) break;
          
          final epData = jsonDecode(epBody);
          lastPage = epData['last_page'] ?? 1;
          final items = epData['data'];
          
          if (items is List) {
            for (final ep in items) {
              final session = ep['session']?.toString() ?? '';
              if (session.isEmpty) continue;
              
              String upload = '';
              final dt = DateTime.tryParse(ep['created_at']?.toString() ?? '');
              if (dt != null) upload = dt.millisecondsSinceEpoch.toString();
              
              chapters.add(MChapter(
                name: 'Episode ${ep['episode']}',
                url: 'https://animepahe.pw/play/$animeSession/$session',
                dateUpload: upload,
              ));
            }
          }
          page++;
        } while (page <= lastPage && page <= 20);

        chapters.sort((a, b) {
          final na = int.tryParse((a.name ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          final nb = int.tryParse((b.name ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          return nb.compareTo(na);
        });
      }

      return MManga(name: name, link: url, imageUrl: imageUrl, description: description, genre: genres, status: status, chapters: chapters);
    } catch (e) {
      return MManga(name: 'Error', link: url);
    }
  }

  @override
  Future<List<MVideo>> getVideoList(String url) async {
    try {
      final html = await _fetchWithBypass(url, expectJson: false);
      if (html.isEmpty) return [];

      final servers = <Map<String, String>>[];
      final seen = <String>[];
      String remaining = html;
      final srcPattern = r'''data-src\s*=\s*"([^"]*kwik[^"]*)"''';

      while (remaining.isNotEmpty) {
        final src = regExp(remaining, srcPattern, '', 1, 1);
        if (src.isEmpty) break;
        
        final tagStart = remaining.indexOf('data-src="$src"');
        if (tagStart < 0) break;
        
        var tagBegin = tagStart;
        while (tagBegin > 0 && remaining[tagBegin] != '<') tagBegin--;
        final tagEnd = remaining.indexOf('>', tagStart);
        if (tagEnd < 0) break;
        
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
      
      if (servers.isEmpty) return [];

      final videos = <MVideo>[];
      for (final server in servers) {
        try {
          // Kwik isteğinde de aynı User-Agent'ı kullanmak kritik öneme sahiptir
          final kwikRes = await client.get(Uri.parse(server['url']!), headers: {
            'Referer': 'https://animepahe.pw/',
            'User-Agent': _userAgent,
          });
          
          if (kwikRes.statusCode != 200) continue;
          
          final unpacked = unpackJsAndCombine(kwikRes.body);
          if (unpacked.isEmpty) continue;

          String hlsUrl = regExp(unpacked, r'''source\s*=\s*["']([^"']+\.m3u8[^"']*)["']''', '', 1, 1);
          if (hlsUrl.isEmpty) {
            hlsUrl = regExp(unpacked, r'''(https?://[^\s'"<>]+\.m3u8[^\s'"<>]*)''', '', 1, 1);
          }
          if (hlsUrl.isEmpty) continue;
          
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

          videos.add(MVideo(hlsUrl, quality, hlsUrl, headers: {
            'Referer': 'https://kwik.cx/',
            'Origin': 'https://kwik.cx',
            'User-Agent': _userAgent,
          }));
        } catch (e) {
          continue;
        }
      }
      return videos;
    } catch (e) {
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
