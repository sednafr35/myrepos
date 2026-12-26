
import 'package:mangayomi/bridge_lib.dart';
import 'dart:convert';

class AnimePaheSource extends MProvider {
  AnimePaheSource({required this.source});

  MSource source;
  final Client client = Client();

  @override
  bool get supportsLatest => true;

  @override
  Map<String, String> get headers => {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'Referer': 'https://animepahe.com/',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  String encodeQuery(String text) {
    String out = '';
    for (int i = 0; i < text.length; i++) {
      final c = text[i];
      if (c == ' ') {
        out += '%20';
      } else if (c == '&') {
        out += '%26';
      } else if (c == '#') {
        out += '%23';
      } else if (c == '?') {
        out += '%3F';
      } else {
        out += c;
      }
    }
    return out;
  }

  bool isJson(String body) {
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
      final url = 'https://animepahe.com/api?m=airing&page=' + page.toString();
      String body = '';

      final res = await client.get(Uri.parse(url), headers: headers);
      if (res.statusCode == 200 && isJson(res.body)) {
        body = res.body;
      } else {
        body = await evaluateJavascriptViaWebview(url, headers, [], time: 15);
      }

      if (!isJson(body)) return MPages([], false);

      final data = jsonDecode(body);
      final list = <MManga>[];
      final items = data['data'];

      if (items is List) {
        for (final item in items) {
          final title = item['anime_title'];
          final session = item['anime_session'];
          final snapshot = item['snapshot'];
          list.add(MManga(
            name: title == null ? '' : title.toString(),
            link: 'https://animepahe.com/anime/' + (session == null ? '' : session.toString()),
            imageUrl: snapshot == null ? '' : snapshot.toString(),
          ));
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
      
      final url = 'https://animepahe.com/api?m=search&q=' + encodeQuery(query) + '&page=' + page.toString();
      String body = '';

      final res = await client.get(Uri.parse(url), headers: headers);
      if (res.statusCode == 200 && isJson(res.body)) {
        body = res.body;
      } else {
        body = await evaluateJavascriptViaWebview(url, headers, [], time: 15);
      }

      if (!isJson(body)) return MPages([], false);

      final data = jsonDecode(body);
      final list = <MManga>[];
      final items = data['data'];

      if (items is List) {
        for (final item in items) {
          final title = item['title'] == null ? '' : item['title'].toString();
          final year = item['year'] == null ? '?' : item['year'].toString();
          final session = item['session'] == null ? '' : item['session'].toString();
          final poster = item['poster'] == null ? '' : item['poster'].toString();
          list.add(MManga(
            name: title + ' (' + year + ')',
            link: 'https://animepahe.com/anime/' + session,
            imageUrl: poster,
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
      final titleEl = doc.selectFirst('h1');
      if (titleEl != null) {
        name = titleEl.text.trim();
      }

      String imageUrl = '';
      final imgEl = doc.selectFirst('img.img-responsive');
      if (imgEl != null) {
        final src = imgEl.attr('src');
        if (src != null) imageUrl = src;
      }

      String description = '';
      final descEl = doc.selectFirst('div.anime-synopsis');
      if (descEl != null) {
        description = descEl.text.trim();
      }

      final genres = <String>[];
      final genreLinks = doc.select('div.anime-genre a');
      for (final a in genreLinks) {
        final t = a.text.trim();
        if (t.isNotEmpty) genres.add(t);
      }

      
      Status status = Status.unknown;
      final statusEl = doc.selectFirst('div.anime-status');
      if (statusEl != null) {
        final s = statusEl.text.trim().toLowerCase();
        if (s.contains('airing') || s.contains('ongoing')) {
          status = Status.ongoing;
        } else if (s.contains('finished') || s.contains('completed')) {
          status = Status.completed;
        }
      }

      final chapters = <MChapter>[];
      final parts = url.split('/anime/');
      final animeSession = parts.length > 1 ? parts[1] : '';

      int page = 1;
      int lastPage = 1;

      do {
        final epUrl = 'https://animepahe.com/api?m=release&id=' + animeSession +
            '&sort=episode_asc&page=' + page.toString();
        final epRes = await client.get(Uri.parse(epUrl), headers: headers);
        if (epRes.statusCode != 200) break;
        if (!isJson(epRes.body)) break;

        final epData = jsonDecode(epRes.body);
        lastPage = epData['last_page'] == null ? 1 : epData['last_page'] as int;
        final items = epData['data'];

        if (items is List) {
          for (final ep in items) {
            final epNum = ep['episode'] == null ? '' : ep['episode'].toString();
            final session = ep['session'] == null ? '' : ep['session'].toString();
            chapters.add(MChapter(
              name: 'Episode ' + epNum,
              url: 'https://animepahe.com/play/' + animeSession + '/' + session,
            ));
          }
        }

        page++;
      } while (page <= lastPage && page <= 20);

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
      
      final srcPattern = r'''data-src\s*=\s*"([^"]*kwik[^"]*)"''';

      while (remaining.isNotEmpty) {
        final src = regExp(remaining, srcPattern, '', 1, 1);
        if (src.isEmpty) break;

        final tagStart = remaining.indexOf('data-src="' + src + '"');
        if (tagStart < 0) break;

        var tagBegin = tagStart;
        while (tagBegin > 0 && remaining[tagBegin] != '<') {
          tagBegin--;
        }
        var tagEnd = remaining.indexOf('>', tagStart);
        if (tagEnd < 0) break;

        final fullTag = remaining.substring(tagBegin, tagEnd + 1);
        
        final cleanSrc = regExp(src, r'kwik\.(si|yt|cx)', 'kwik.cx', 0, 0);

        if (!seen.contains(cleanSrc)) {
          seen.add(cleanSrc);
          final fansub = regExp(fullTag, r'''data-fansub\s*=\s*"([^"]*)"''', '', 1, 1);
          final resolution = regExp(fullTag, r'''data-resolution\s*=\s*"([^"]*)"''', '', 1, 1);
          final audio = regExp(fullTag, r'''data-audio\s*=\s*"([^"]*)"''', '', 1, 1);
          servers.add({
            'url': cleanSrc,
            'fansub': fansub,
            'resolution': resolution,
            'audio': audio,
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

          
          String hlsUrl = regExp(
            unpacked,
            r'''source\s*=\s*["']([^"']+\.m3u8[^"']*)["']''',
            '', 1, 1,
          );
          if (hlsUrl.isEmpty) {
            hlsUrl = regExp(
              unpacked,
              r'''(https?://[^\s'"<>]+\.m3u8[^\s'"<>]*)''',
              '', 1, 1,
            );
          }
          if (hlsUrl.isEmpty) continue;

          hlsUrl = hlsUrl
              .replaceAll(RegExp(r'\\+$'), '')
              .replaceAll('/stream/', '/hls/')
              .replaceAll('uwu.m3u8', 'owo.m3u8');

          String quality = '';
          if (server['fansub']!.isNotEmpty) quality += server['fansub']! + ' · ';
          if (server['resolution']!.isNotEmpty) quality += server['resolution']! + 'p';
          if (server['audio'] == 'eng') {
            quality += ' (Eng Dub)';
          } else {
            quality += ' (Sub)';
          }
          if (quality.isEmpty) quality = 'Server';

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
    return [];
  }

  @override
  List<dynamic> getFilterList() => [];

  @override
  List<dynamic> getSourcePreferences() => [];
}

AnimePaheSource main(MSource source) {
  return AnimePaheSource(source: source);
}
