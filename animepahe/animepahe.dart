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
  Map<String, String> get headers => {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'Referer': 'https://animepahe.com/',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  bool _isJson(String body) {
    final t = body.trim();
    if (t.isEmpty) return false;
    return t.startsWith('{') || t.startsWith('[');
  }

  @override
  Future<MPages> getPopular(int page) async {
    return getLatestUpdates(page);
  }

  @override
  Future<MPages> getLatestUpdates(int page) async {
    try {
      final url = 'https://animepahe.com/api?m=airing&page=$page';
      String body = '';

      final res = await client.get(Uri.parse(url), headers: headers);
      if (res.statusCode == 200 && _isJson(res.body)) {
        body = res.body;
      } else {
        body = await evaluateJavascriptViaWebview(url, headers, [], time: 15);
      }

      if (!_isJson(body)) return MPages([], false);

      final data = jsonDecode(body);
      final list = <MManga>[];
      final items = data['data'];

      if (items is List) {
        for (final item in items) {
          final title = item['anime_title']?.toString() ?? '';
          final session = item['anime_session']?.toString() ?? '';
          final snapshot = item['snapshot']?.toString() ?? '';
          
          if (session.isNotEmpty) {
            list.add(MManga(
              name: title,
              link: 'https://animepahe.com/anime/$session',
              imageUrl: snapshot,
            ));
          }
        }
      }

      final hasNext = data['next_page_url'] != null;
      return MPages(list, hasNext);
    } catch (e) {
      return MPages([], false);
    }
  }

  @override
  Future<MPages> search(String query, int page, FilterList filterList) async {
    try {
      // Kura/Dart'ın yerleşik URI kodlamasını kullanmak özel fonksiyondan çok daha güvenlidir
      final encodedQuery = Uri.encodeQueryComponent(query);
      final url = 'https://animepahe.com/api?m=search&q=$encodedQuery&page=$page';
      String body = '';

      final res = await client.get(Uri.parse(url), headers: headers);
      if (res.statusCode == 200 && _isJson(res.body)) {
        body = res.body;
      } else {
        body = await evaluateJavascriptViaWebview(url, headers, [], time: 15);
      }

      if (!_isJson(body)) return MPages([], false);

      final data = jsonDecode(body);
      final list = <MManga>[];
      final items = data['data'];

      if (items is List) {
        for (final item in items) {
          final title = item['title']?.toString() ?? '';
          final year = item['year']?.toString() ?? '?';
          final session = item['session']?.toString() ?? '';
          final poster = item['poster']?.toString() ?? '';
          
          if (session.isNotEmpty) {
            list.add(MManga(
              name: '$title ($year)',
              link: 'https://animepahe.com/anime/$session',
              imageUrl: poster,
            ));
          }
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
      String html = '';
      final res = await client.get(Uri.parse(url), headers: headers);
      
      if (res.statusCode == 200 && !res.body.trim().startsWith('<!DOCTYPE')) {
        html = res.body;
      } else {
        html = await evaluateJavascriptViaWebview(url, headers, [], time: 15);
      }

      if (html.isEmpty) return MManga(name: 'Error', link: url);

      final doc = parseHtml(html);

      String name = 'Unknown';
      final titleEl = doc.selectFirst('h1') ?? doc.selectFirst('span.title');
      if (titleEl != null) {
        name = titleEl.text?.trim() ?? 'Unknown';
      }

      String imageUrl = '';
      final imgEl = doc.selectFirst('img.img-responsive') ?? doc.selectFirst('div.anime-poster a img');
      if (imgEl != null) {
        imageUrl = imgEl.attr('src') ?? imgEl.attr('data-src') ?? '';
      }

      String description = '';
      final descEl = doc.selectFirst('div.anime-synopsis');
      if (descEl != null) {
        description = descEl.text?.trim() ?? '';
      }

      final genres = <String>[];
      final genreLinks = doc.select('div.anime-genre ul li a');
      for (final a in genreLinks) {
        final t = a.text?.trim() ?? '';
        if (t.isNotEmpty) genres.add(t);
      }

      Status status = Status.unknown;
      // AnimePahe'de durum genellikle başlık yanında veya belirli bir span içinde olur
      final statusText = html.toLowerCase();
      if (statusText.contains('airing') || statusText.contains('ongoing') || statusText.contains('currently airing')) {
        status = Status.ongoing;
      } else if (statusText.contains('finished') || statusText.contains('completed')) {
        status = Status.completed;
      }

      final chapters = <MChapter>[];
      final parts = url.split('/anime/');
      final animeSession = parts.length > 1 ? parts[1].split('/').first : '';

      if (animeSession.isEmpty) return MManga(name: name, link: url, imageUrl: imageUrl, description: description, genre: genres, status: status, chapters: chapters);

      int page = 1;
      int lastPage = 1;

      do {
        final epUrl = 'https://animepahe.com/api?m=release&id=$animeSession&sort=episode_asc&page=$page';
        final epRes = await client.get(Uri.parse(epUrl), headers: headers);
        
        if (epRes.statusCode != 200 || !_isJson(epRes.body)) break;

        final epData = jsonDecode(epRes.body);
        lastPage = epData['last_page'] ?? 1;
        final items = epData['data'];

        if (items is List) {
          for (final ep in items) {
            final epNum = ep['episode']?.toString() ?? '';
            final session = ep['session']?.toString() ?? '';
            
            if (session.isNotEmpty) {
              chapters.add(MChapter(
                name: 'Bölüm $epNum',
                url: 'https://animepahe.com/play/$animeSession/$session',
                dateUpload: ep['created_at']?.toString() ?? '',
              ));
            }
          }
        }
        page++;
      } while (page <= lastPage && page <= 20); // 20 sayfa güvenlik sınırı

      // Bölümleri ters çevir (en yeni en üstte)
      chapters.sort((a, b) {
        final nameA = a.name?.replaceAll(RegExp(r'[^0-9]'), '') ?? '0';
        final nameB = b.name?.replaceAll(RegExp(r'[^0-9]'), '') ?? '0';
        return int.parse(nameB).compareTo(int.parse(nameA));
      });

      return MManga(
        name: name,
        link: url,
        imageUrl: imageUrl,
        description: description,
        genre: genres,
        status: status,
        chapters: chapters,
      );
    } catch (e) {
      return MManga(name: 'Error', link: url);
    }
  }

  @override
  Future<List<MVideo>> getVideoList(String url) async {
    try {
      String html = '';
      final res = await client.get(Uri.parse(url), headers: headers);
      
      if (res.statusCode == 200 && !res.body.trim().startsWith('<!DOCTYPE')) {
        html = res.body;
      } else {
        html = await evaluateJavascriptViaWebview(url, headers, [], time: 15);
      }

      if (html.isEmpty) return [];

      final servers = <Map<String, String>>[];
      final seen = <String>[];

      String remaining = html;
      // Kwik sağlayıcılarını yakalamak için geliştirilmiş regex
      final srcPattern = r'''data-src\s*=\s*"([^"]*kwik[^"]*)"''';

      while (remaining.isNotEmpty) {
        final src = regExp(remaining, srcPattern, '', 1, 1);
        if (src.isEmpty) break;

        final tagStart = remaining.indexOf('data-src="$src"');
        if (tagStart < 0) break;

        var tagBegin = tagStart;
        while (tagBegin > 0 && remaining[tagBegin] != '<') {
          tagBegin--;
        }
        var tagEnd = remaining.indexOf('>', tagStart);
        if (tagEnd < 0) break;

        final fullTag = remaining.substring(tagBegin, tagEnd + 1);
        final cleanSrc = regExp(src, r'kwik\.(si|yt|cx|pm)', 'kwik.cx', 0, 0);

        if (!seen.contains(cleanSrc)) {
          seen.add(cleanSrc);
          final fansub = regExp(fullTag, r'''data-fansub\s*=\s*"([^"]*)"''', '', 1, 1);
          final resolution = regExp(fullTag, r'''data-resolution\s*=\s*"([^"]*)"''', '', 1, 1);
          final audio = regExp(fullTag, r'''data-audio\s*=\s*"([^"]*)"''', '', 1, 1);
          
          servers.add({
            'url': cleanSrc,
            'fansub': fansub.isEmpty ? 'RAW' : fansub,
            'resolution': resolution.isEmpty ? '720' : resolution,
            'audio': audio.isEmpty ? 'sub' : audio,
          });
        }

        remaining = remaining.substring(tagEnd + 1);
      }

      if (servers.isEmpty) return [];

      final videos = <MVideo>[];

      for (final server in servers) {
        try {
          final kwikRes = await client.get(
            Uri.parse(server['url']!),
            headers: {
              'Referer': 'https://animepahe.com/',
              'User-Agent': headers['User-Agent']!,
            },
          );
          
          if (kwikRes.statusCode != 200) continue;

          final unpacked = unpackJsAndCombine(kwikRes.body);
          if (unpacked.isEmpty) continue;

          String hlsUrl = regExp(unpacked, r'''source\s*=\s*["']([^"']+\.m3u8[^"']*)["']''', '', 1, 1);
          
          if (hlsUrl.isEmpty) {
            hlsUrl = regExp(unpacked, r'''(https?://[^\s'"<>]+\.m3u8[^\s'"<>]*)''', '', 1, 1);
          }
          
          if (hlsUrl.isEmpty) continue;

          // Kurl/Kwik URL düzeltmeleri
          hlsUrl = hlsUrl
              .replaceAll(RegExp(r'\\+$'), '')
              .replaceAll('/stream/', '/hls/')
              .replaceAll('uwu.m3u8', 'owo.m3u8');

          String quality = '';
          if (server['resolution']!.isNotEmpty) {
            quality += '${server['resolution']}p';
          }
          
          if (server['audio'] == 'eng' || server['audio'] == 'dub') {
            quality += ' Dub';
          } else {
            quality += ' Sub';
          }
          
          if (server['fansub']!.isNotEmpty && server['fansub'] != 'RAW') {
            quality += ' [${server['fansub']}]';
          }

          videos.add(MVideo(
            hlsUrl,
            quality,
            hlsUrl,
            headers: {
              'Referer': 'https://kwik.cx/',
              'Origin': 'https://kwik.cx',
              'User-Agent': headers['User-Agent']!,
            },
          ));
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
  Future<List<String>> getPageList(String url) async {
    return []; // Video kaynağı olduğu için boş dönmek doğrudur
  }

  @override
  List<dynamic> getFilterList() => [];

  @override
  List<dynamic> getSourcePreferences() => [];
}

AnimePaheSource main(MSource source) {
  return AnimePaheSource(source: source);
}
