  static Future<ExtractResult> extract(String url) async {
    final clean = url.trim();
    final lower = clean.toLowerCase();

    await RemoteExtractors.getConfig();

    // 1) يوتيوب: استخراج سريع مع استرداد فوري عند التعثر
    if (lower.contains('youtube.com') || lower.contains('youtu.be')) {
      return _youtubeWithRecovery(clean);
    }

    // 2) رابط ملف مباشر بامتداد معروف
    final direct = _direct(clean);
    if (direct != null) return direct;

    // 3) مواقع لها مزوّد خاص (تيك توك، X، فيميو، تيليجرام)
    if (_hasDedicatedProvider(lower)) {
      final site = await _siteProvider(clean, lower);
      if (site != null && !site.isEmpty) return site;
    }

    // 4) رابط مباشر بدون امتداد (نفحص نوع الملف)
    if (!_isFacebook(lower)) {
      final probed = await _probe(clean);
      if (probed != null && !probed.isEmpty) return probed;
    }

    // 5) استرداد عبر صفحة الويب العامة
    final web = await _webPage(clean);
    if (!web.isEmpty) return web;

    // 6) المحرك الاحتياطي yt-dlp (يعمل تلقائياً على ويندوز عند توفره)
    final ytdlpFallback = await YtDlpEngine.extractFallback(clean);
    if (ytdlpFallback != null && !ytdlpFallback.isEmpty) {
      return ytdlpFallback;
    }

    return web;
  }

  static Future<ExtractResult> _youtubeWithRecovery(String url) async {
    try {
      return await _youtube(url);
    } catch (_) {
      // محاولة الاسترداد عبر yt-dlp (على ويندوز)
      final ytdlp = await YtDlpEngine.extractFallback(url);
      if (ytdlp != null && !ytdlp.isEmpty) {
        return ytdlp;
      }

      // استرداد سريع للعنوان والصورة المصغرة عبر oEmbed
      try {
        final oembedUrl = await RemoteExtractors.youtubeOembedUrl(url);
        final res = await http
            .get(Uri.parse(oembedUrl))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          final data = jsonDecode(utf8.decode(res.bodyBytes));
          if (data is Map) {
            final title = data['title']?.toString();
            final thumb = data['thumbnail_url']?.toString();
            final images = <MediaOption>[];
            if (thumb != null && thumb.startsWith('http')) {
              images.add(MediaOption(
                title: 'تحميل الصورة المصغرة (Original)',
                subtitle: 'استرداد سريع عبر oEmbed',
                type: 'image',
                url: thumb,
                ext: 'jpg',
                fileName: '${_safeTitle(title ?? 'Mawja')}.jpg',
              ));
            }
            if (images.isNotEmpty) {
              return ExtractResult(title: title, images: images);
            }
          }
        }
      } catch (_) {}

      return ExtractResult(title: 'Mawja');
    }
  }

  static Future<ExtractResult> _youtube(String url) async {
    final yt = YoutubeExplode();
    try {
      final video =
          await yt.videos.get(url).timeout(const Duration(seconds: 12));
      final manifest = await yt.videos.streamsClient
          .getManifest(video.id)
          .timeout(const Duration(seconds: 15));
      final base = _safeTitle(video.title);

      final videos = <MediaOption>[];
      final seen = <String>{};

      final muxed = manifest.muxed.toList()
        ..sort((a, b) =>
            b.videoResolution.height.compareTo(a.videoResolution.height));
      final muxedHeights = <int>{};
      for (final s in muxed) {
        final h = s.videoResolution.height;
        muxedHeights.add(h);
        if (!seen.add('${h}p')) continue;
        videos.add(MediaOption(
          title: 'فيديو MP4 — ${h}p',
          subtitle: '${_mb(s.size.totalBytes)} • صوت وصورة',
          type: 'video',
          url: s.url.toString(),
          ext: 'mp4',
          height: h,
          fileName: '$base [${h}p].mp4',
          source: s,
        ));
      }

      final audios = <MediaOption>[];
      final audioStreams = manifest.audioOnly.toList()
        ..sort((a, b) =>
            b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
      final seenAudio = <String>{};
      for (final a in audioStreams) {
        final ext = a.container.name == 'mp4' ? 'm4a' : a.container.name;
        if (!seenAudio.add(ext)) continue;
        audios.add(MediaOption(
          title: 'صوت فقط ($ext) — ${a.bitrate.kiloBitsPerSecond.round()} kbps',
          subtitle: _mb(a.size.totalBytes),
          type: 'audio',
          url: a.url.toString(),
          ext: ext,
          audioFormat: ext,
          fileName: '$base.$ext',
          source: a,
        ));
      }

      if (Mp3Converter.supported && audioStreams.isNotEmpty) {
        final m4aList =
            audioStreams.where((a) => a.container.name == 'mp4').toList();
        final bestAudio =
            m4aList.isNotEmpty ? m4aList.first : audioStreams.first;
        audios.insert(
          0,
          MediaOption(
            title: 'صوت MP3 (تحويل تلقائي)',
            subtitle:
                'يُحمَّل بأفضل جودة ثم يُحوَّل • ${_mb(bestAudio.size.totalBytes)} تقريباً',
            type: 'audio',
            url: bestAudio.url.toString(),
            ext: 'mp3',
            audioFormat: 'mp3',
            fileName: '$base.mp3',
            source: bestAudio,
            toMp3: true,
          ),
        );
        audios.insert(
          1,
          MediaOption(
            title: 'صوت OPUS (تحويل صوتي)',
            subtitle:
                'صوت مضغوط عالي الكفاءة • ${_mb(bestAudio.size.totalBytes)} تقريباً',
            type: 'audio',
            url: bestAudio.url.toString(),
            ext: 'opus',
            audioFormat: 'opus',
            fileName: '$base.opus',
            source: bestAudio,
            toMp3: false,
          ),
        );
      }

      if (Platform.isAndroid) {
        final m4aAudio =
            audioStreams.where((a) => a.container.name == 'mp4').toList();
        if (m4aAudio.isNotEmpty) {
          final aud = m4aAudio.first;
          final vOnly = manifest.videoOnly
              .where((v) => v.videoCodec.toLowerCase().startsWith('avc'))
              .toList()
            ..sort((a, b) {
              final c = b.videoResolution.height
                  .compareTo(a.videoResolution.height);
              if (c != 0) return c;
              return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
            });
          for (final v in vOnly) {
            final h = v.videoResolution.height;
            if (muxedHeights.contains(h)) continue;
            if (!seen.add('${h}p')) continue;
            videos.add(MediaOption(
              title: 'فيديو MP4 — ${h}p (جودة عالية)',
              subtitle:
                  '${_mb(v.size.totalBytes + aud.size.totalBytes)} • دمج الصوت تلقائياً',
              type: 'video',
              url: v.url.toString(),
              ext: 'mp4',
              height: h,
              fileName: '$base [${h}p].mp4',
              source: v,
              mergeAudio: aud,
            ));
          }
        }
      }

      videos.sort((a, b) => b.height.compareTo(a.height));

      final images = <MediaOption>[
        MediaOption(
          title: 'تحميل الصورة المصغرة (Original)',
          subtitle: 'حفظ مباشر إلى مجلد التحميلات',
          type: 'image',
          url: video.thumbnails.highResUrl,
          ext: 'jpg',
          fileName: '$base.jpg',
        ),
      ];

      return ExtractResult(
        title: video.title,
        videos: videos,
        audios: audios,
        images: images,
      );
    } finally {
      yt.close();
    }
  }
