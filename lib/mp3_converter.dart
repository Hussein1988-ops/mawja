import 'dart:async';
import 'dart:io';
import 'package:su3_flutter_audio_converter/su3_flutter_audio_converter.dart'
    as su3;

/// محول الصوتيات المتعدد الصيغ لأندرويد (FFmpeg + LAME عبر su3_flutter_audio_converter)
class Mp3Converter {
  static bool get supported => true;

  /// فحص قدرات المحرك والملف المصدر (إن وُجد)
  static Future> probeCapabilities({
    String? sampleInputPath,
  }) async {
    final result = <String, dynamic>{
      'platform': Platform.operatingSystem,
      'engine_bridge': true,
      'supported_formats': const [
        'mp3',
        'm4a',
        'aac',
        'opus',
        'ogg',
        'wav',
        'flac',
      ],
    };

    if (sampleInputPath != null && sampleInputPath.isNotEmpty) {
      final f = File(sampleInputPath);
      final exists = await f.exists();
      final bytes = exists ? await f.length() : 0;
      result['sample_exists'] = exists;
      result['sample_bytes'] = bytes;
    }
    return result;
  }

  /// تحويل الصوت إلى MP3 أو صيغة صوتية أخرى مدعومة
  static Future<bool> convert({
    required String inputPath,
    required String outputPath,
    String targetFormat = 'mp3',
    int bitrateKbps = 192,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final inFile = File(inputPath);
    if (!await inFile.exists() || await inFile.length() == 0) {
      return false;
    }

    final normalizedFormat =
        targetFormat.trim().toLowerCase().replaceAll('.', '');
    final converter = su3.AudioConverter();
    final token = su3.CancelToken();
    var finished = false;

    if (isCancelled != null) {
      unawaited(() async {
        while (!finished) {
          if (isCancelled()) {
            token.cancel();
            break;
          }
          await Future.delayed(const Duration(milliseconds: 400));
        }
      }());
    }

    try {
      final options = _buildOptionsForFormat(normalizedFormat, bitrateKbps);
      await converter.convert(
        inputPath: inputPath,
        outputPath: outputPath,
        options: options,
        onProgress: (p) {
          if (onProgress != null) onProgress(p);
        },
        cancelToken: token,
      );

      final outFile = File(outputPath);
      if (!await outFile.exists() || await outFile.length() < 1024) {
        return false;
      }
      if (onProgress != null) onProgress(1.0);
      return true;
    } catch (_) {
      try {
        final outFile = File(outputPath);
        if (await outFile.exists()) await outFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      finished = true;
    }
  }

  static su3.ConvertOptions _buildOptionsForFormat(
    String fmt,
    int bitrateKbps,
  ) {
    for (final candidate in su3.AudioFormat.values) {
      if (candidate.name.toLowerCase() == fmt) {
        return su3.ConvertOptions(
          outputFormat: candidate,
          bitrateKbps: bitrateKbps,
        );
      }
    }
    return su3.ConvertOptions(
      outputFormat: su3.AudioFormat.mp3,
      bitrateKbps: bitrateKbps,
    );
  }
}
