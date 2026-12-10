import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

/// محرك الصوت لـ Hu92player: يستمر بالعمل مع إغلاق الشاشة أو الخروج من التطبيق
/// ويظهر له إشعار فيه أزرار (السابق / إيقاف / التالي).
class Hu92AudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _p = AudioPlayer();
  int _index = 0;

  Hu92AudioHandler() {
    _p.playbackEventStream.listen((_) => _broadcast());
    _p.playingStream.listen((_) => _broadcast());
    _p.durationStream.listen((d) {
      final cur = mediaItem.value;
      if (d != null && cur != null && cur.duration != d) {
        mediaItem.add(cur.copyWith(duration: d));
      }
    });
    _p.processingStateStream.listen((s) {
      if (s == ProcessingState.completed) _onCompleted();
    });
  }

  /// يبدأ تشغيل قائمة من [index]
  Future<void> playQueue(List<MediaItem> items, int index) async {
    queue.add(items);
    await _playAt(index);
  }

  Future<void> _playAt(int i) async {
    final q = queue.value;
    if (i < 0 || i >= q.length) return;
    _index = i;
    final item = q[i];
    mediaItem.add(item);
    try {
      await _p.setAudioSource(AudioSource.uri(Uri.parse(item.id)));
      unawaited(_p.play());
    } catch (_) {
      playbackState.add(playbackState.value.copyWith(
        processingState: AudioProcessingState.error,
        playing: false,
      ));
    }
  }

  void _onCompleted() {
    if (_index < queue.value.length - 1) {
      _playAt(_index + 1);
    }
  }

  void _broadcast() {
    final playing = _p.playing;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_p.processingState]!,
      playing: playing,
      updatePosition: _p.position,
      bufferedPosition: _p.bufferedPosition,
      speed: _p.speed,
      queueIndex: _index,
    ));
  }

  @override
  Future<void> play() => _p.play();

  @override
  Future<void> pause() => _p.pause();

  @override
  Future<void> seek(Duration position) => _p.seek(position);

  @override
  Future<void> setSpeed(double speed) => _p.setSpeed(speed);

  @override
  Future<void> skipToNext() => _playAt(_index + 1);

  @override
  Future<void> skipToPrevious() {
    // إذا مرّت ثوانٍ على المقطع نعيده من بدايته أولاً (سلوك المشغلات المعتاد)
    if (_p.position > const Duration(seconds: 3) || _index == 0) {
      return _p.seek(Duration.zero);
    }
    return _playAt(_index - 1);
  }

  @override
  Future<void> skipToQueueItem(int index) => _playAt(index);

  @override
  Future<void> stop() async {
    await _p.stop();
    await super.stop();
  }
}

class Hu92Audio {
  static Hu92AudioHandler? _handler;

  /// تُنشأ الخدمة عند أول تشغيل صوت فقط (لا تؤثر على بدء التطبيق)
  static Future<Hu92AudioHandler> handler() async {
    return _handler ??= await AudioService.init(
      builder: () => Hu92AudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.mawja.hu92player.audio',
        androidNotificationChannelName: 'Hu92player',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  }
}
