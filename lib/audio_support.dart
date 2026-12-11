import 'dart:io';
import 'mp3_converter.dart';

/// الصيغ الصوتية المدعومة في مكتبة موجة الصوتية
enum MawjaAudioFormat {
  mp3('mp3', 'audio/mpeg', 192, true),
  m4a('m4a', 'audio/mp4', 192, false),
  aac('aac', 'audio/aac', 160, false),
  opus('opus', 'audio/opus', 128, false),
  ogg('ogg', 'audio/ogg', 160, false),
  wav('wav', 'audio/wav', 1411, false),
  flac('flac', 'audio/flac', 0, false);

  final String ext;
  final String mimeType;
  final int defaultBitrateKbps;
  final bool requiresEncoder;

  const MawjaAudioFormat(
    this.ext,
    this.mimeType,
    this.defaultBitrateKbps,
    this.requiresEncoder,
  );

  static MawjaAudioFormat fromName(String? raw) {
    final v = (raw ?? 'mp3').trim().toLowerCase().replaceAll('.', '');
    for (final f in MawjaAudioFormat.values) {
      if (f.name == v || f.ext == v) return f;
    }
    return MawjaAudioFormat.mp3;
  }
}

/// أمر تحميل صوتي واستخراج من فيديو / تحويل متعدد الصيغ
class AudioExtractCommand {
  final String sourceUrl;
  final String? videoUrl;
  final int? tag;
  final int knownSize;
  final MawjaAudioFormat targetFormat;
  final int bitrateKbps;
  final String outputPath;

  const AudioExtractCommand({
    required this.sourceUrl,
    this.videoUrl,
    this.tag,
    this.knownSize = 0,
    this.targetFormat = MawjaAudioFormat.mp3,
    int? bitrateKbps,
    required this.outputPath,
  }) : bitrateKbps = bitrateKbps ?? targetFormat.defaultBitrateKbps;

  factory AudioExtractCommand.fromJob(Map<String, dynamic> job) {
    final rawFmt = job['audioFormat'] ??
        job['format'] ??
        (job['toMp3'] == true ? 'mp3' : 'm4a');
    final fmt = MawjaAudioFormat.fromName(rawFmt?.toString());
    final rawBitrate = (job['mp3Bitrate'] ?? job['audioBitrate'] as num?)?.toInt();
    return AudioExtractCommand(
      sourceUrl: (job['url'] ?? '').toString(),
      videoUrl: job['videoUrl']?.toString(),
      tag: (job['tag'] as num?)?.toInt(),
      knownSize: (job['size'] as num?)?.toInt() ?? 0,
      targetFormat: fmt,
      bitrateKbps: (rawBitrate != null && rawBitrate > 0)
          ? rawBitrate
          : fmt.defaultBitrateKbps,
      outputPath: (job['path'] ?? '').toString(),
    );
  }
}

/// مكتبة دعم الصوتيات المتكاملة لتطبيق موجة
class MawjaAudioEngine {
  static bool get isSupported => Mp3Converter.supported;

  /// فحص جاهزية محرك FFmpeg/FFprobe والصيغ الصوتية
  static Future> probeEngine({
    String? sampleInputPath,
  }) async {
    return Mp3Converter.probeCapabilities(sampleInputPath: sampleInputPath);
  }

  /// تحويل ملف صوتي مصدر (مستخرج من فيديو أو ستريم صوتي) إلى الصيغة المطلوبة
  static Future<bool> convertToFormat({
    required String inputPath,
    required String outputPath,
    required MawjaAudioFormat format,
    int? bitrateKbps,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final inFile = File(inputPath);
    if (!await inFile.exists() || await inFile.length() < 512) {
      return false;
    }

    final effectiveBitrate =
        (bitrateKbps != null && bitrateKbps > 0)
            ? bitrateKbps
            : format.defaultBitrateKbps;

    // إذا كان الملف المصدر بنفس الصيغة المطلوبة (مثل m4a أو opus أو mp3)
    // ونفس معدل البت أو لا يتطلب إعادة ترميز
    final inputLower = inputPath.toLowerCase();
    final sameExt = inputLower.endsWith('.${format.ext}') ||
        (format == MawjaAudioFormat.m4a && inputLower.endsWith('.mp4')) ||
        (format == MawjaAudioFormat.opus && inputLower.endsWith('.webm'));

    if (sameExt && !format.requiresEncoder) {
      final outFile = File(outputPath);
      if (await outFile.exists()) {
        await outFile.delete();
      }
      await inFile.copy(outputPath);
      if (onProgress != null) onProgress(1.0);
      return await outFile.exists() && await outFile.length() >= 1024;
    }

    return Mp3Converter.convert(
      inputPath: inputPath,
      outputPath: outputPath,
      targetFormat: format.ext,
      bitrateKbps: effectiveBitrate,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  /// التحقق من سلامة الملف الصوتي النهائي
  static Future<bool> isValidAudioFile(String path) async {
    final f = File(path);
    if (!await f.exists()) return false;
    final len = await f.length();
    return len >= 1024;
  }
}
