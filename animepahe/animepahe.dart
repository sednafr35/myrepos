@override
Future<List<MVideo>> getVideoList(String url) async {
  try {
    final html = await _fetchWithBypass(url, expectJson: false);
    if (html == null || html.isEmpty) return [];

    final servers = _extractKwikServers(html);
    if (servers.isEmpty) return [];

    final videos = <MVideo>[];

    for (final server in servers) {
      try {
        final kwikRes = await client.get(
          Uri.parse(server['url']!),
          headers: {'Referer': 'https://animepahe.pw/'},
        );
        if (kwikRes.statusCode != 200) continue;
        final kwikBody = (kwikRes.body ?? '').toString();

        String search = unpackJsAndCombine(kwikBody);
        if (!search.contains('.m3u8')) search = _unpackAll(kwikBody);

        final m = RegExp(r'''https?://[^\s'"<>]+\.m3u8[^\s'"<>]*''').firstMatch(search);
        String hlsUrl = m?.group(0) ?? '';
        if (!hlsUrl.startsWith('http') || !hlsUrl.contains('.m3u8') || hlsUrl.length > 600) continue;

        hlsUrl = hlsUrl
            .replaceAll(RegExp(r'\\+$'), '')
            .replaceAll('/stream/', '/hls/')
            .replaceAll('uwu.m3u8', 'owo.m3u8');

        // TEST 1: Origin OLMADAN (baseline)
        final videoHeaders = <String, String>{
          'Referer': 'https://kwik.cx/',
          'Accept': 'application/vnd.apple.mpegurl',
        };

        bool playable = false;
        try {
          final manifestRes = await client.get(Uri.parse(hlsUrl), headers: videoHeaders);
          final manifest = (manifestRes.body ?? '').toString();
          
          if (manifestRes.statusCode == 200 && manifest.contains('#EXTM3U')) {
            playable = true;
            print('DEBUG [TEST1-noOrigin] manifest OK [${server['resolution']}p]');
            
            // Manifest içeriğini logla (ilk 500 karakter)
            print('DEBUG manifest preview: ${manifest.substring(0, manifest.length > 500 ? 500 : manifest.length)}');
            
            // Alt URL'leri bul ve domain'lerini logla
            final altUrls = RegExp(r'https?://[^\s]+\.m3u8').allMatches(manifest).map((m) => m.group(0)!).toList();
            if (altUrls.isNotEmpty) {
              print('DEBUG manifest has ${altUrls.length} alt playlists');
              // İlk alt URL'nin domain'ini logla
              final firstAlt = Uri.parse(altUrls.first);
              print('DEBUG first alt URL domain: ${firstAlt.host}');
              
              // Alt URL'leri test et
              for (final altUrl in altUrls.take(3)) {
                try {
                  final altRes = await client.get(Uri.parse(altUrl), headers: videoHeaders);
                  if (altRes.statusCode != 200) {
                    print('DEBUG alt URL BLOCKED: $altUrl status=${altRes.statusCode}');
                  } else {
                    print('DEBUG alt URL OK: $altUrl');
                  }
                } catch (e) {
                  print('DEBUG alt URL error: $e');
                }
              }
            }
          } else {
            print('DEBUG [TEST1-noOrigin] manifest FAIL status=${manifestRes.statusCode} [${server['resolution']}p]');
          }
        } catch (e) {
          print('DEBUG manifest check error: $e');
        }

        if (!playable) {
          print('DEBUG getVideoList SKIP not playable: ${server['url']}');
          continue;
        }

        String quality = '';
        if ((server['resolution'] ?? '').isNotEmpty) quality += '${server['resolution']}p';
        quality += (server['audio'] == 'eng' || server['audio'] == 'dub') ? ' Dub' : ' Sub';
        final fansub = server['fansub'] ?? '';
        if (fansub.isNotEmpty && fansub != 'RAW') quality += ' [$fansub]';
        if (quality.isEmpty) quality = 'Server';

        videos.add(MVideo(hlsUrl, quality, hlsUrl, headers: videoHeaders));
        print('DEBUG getVideoList added: $quality -> $hlsUrl');
      } catch (e) {
        print('DEBUG getVideoList error for ${server['url']}: $e');
      }
    }
    print('DEBUG getVideoList final videos count: ${videos.length}');
    return videos;
  } catch (e) {
    print('DEBUG getVideoList error: $e');
    return [];
  }
}
