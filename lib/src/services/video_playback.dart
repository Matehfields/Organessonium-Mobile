import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import '../models/video_stream_source.dart';
import '../repositories/video_progress_repository.dart';
import 'discord_storage_service.dart';
import 'native_video_player_platform.dart';
import 'video_network_priority.dart';

class VideoPlayback with WidgetsBindingObserver {
  VideoPlayback._(
    this.controller,
    this._fileId,
    this._progress,
    this._stamp,
    this._adapter,
    this._registration,
  );
  final VideoPlayerController controller;
  final String _fileId;
  final VideoProgressRepository _progress;
  final (int, int) _stamp;
  final NativeVideoPlayerPlatform? _adapter;
  final VideoSourceRegistration? _registration;
  bool _closed = false;
  bool _wasPlaying = false;
  Duration _lastPosition = Duration.zero;
  DateTime _lastSave = DateTime.now();
  static Future<VideoPlayback> open({
    required VideoStreamSource source,
    required VideoStreamingStorage storage,
    required int prefetch,
    required VideoProgressRepository progress,
    required CancelToken cancelToken,
    void Function(double)? onProgress,
  }) async {
    final stamp = progress.stamp(source.fileId);
    final adapter = NativeVideoPlayerPlatform.install();
    final registration = adapter.register(
      source,
      storage,
      prefetch,
      cancelToken,
      onProgress,
    );
    final controller = VideoPlayerController.networkUrl(registration.uri);
    final playback = VideoPlayback._(
      controller,
      source.fileId,
      progress,
      stamp,
      adapter,
      registration,
    );
    return playback._initialize(cancelToken);
  }

  static Future<VideoPlayback> openLocal({
    required String path,
    required String fileId,
    required VideoProgressRepository progress,
    required CancelToken cancelToken,
  }) {
    return VideoPlayback._(
      VideoPlayerController.file(File(path)),
      fileId,
      progress,
      progress.stamp(fileId),
      null,
      null,
    )._initialize(cancelToken);
  }

  Future<VideoPlayback> _initialize(CancelToken cancelToken) async {
    try {
      await Future.any([
        controller.initialize().timeout(const Duration(seconds: 90)),
        cancelToken.whenCancel.then<void>(
          (_) => cancelToken.checkVideoCancellation(),
        ),
      ]);
      cancelToken.checkVideoCancellation();
      final stored = await _progress.load(_fileId);
      final resume =
          stored?.resumeFor(controller.value.duration.inMilliseconds / 1000) ??
          0;
      if (resume > 0) {
        await controller.seekTo(
          Duration(milliseconds: (resume * 1000).round()),
        );
      }
      cancelToken.checkVideoCancellation();
      _lastPosition = controller.value.position;
      controller.addListener(_changed);
      WidgetsBinding.instance.addObserver(this);
      return this;
    } catch (_) {
      if (_registration != null) {
        _adapter!.unregister(_registration);
      }
      await controller.dispose();
      await _registration?.creationSettled;
      rethrow;
    }
  }

  void _changed() {
    if (_closed || !controller.value.isInitialized) {
      return;
    }
    final value = controller.value;
    final jumped =
        (value.position - _lastPosition).abs() > const Duration(seconds: 2);
    final paused = _wasPlaying && !value.isPlaying;
    _wasPlaying = value.isPlaying;
    _lastPosition = value.position;
    if (jumped ||
        paused ||
        DateTime.now().difference(_lastSave).inSeconds >= 10 ||
        value.isCompleted) {
      unawaited(flush());
    }
  }

  Future<void> flush() {
    if (!controller.value.isInitialized) {
      return Future.value();
    }
    _lastSave = DateTime.now();
    return _progress.save(
      _fileId,
      _stamp,
      controller.value.position.inMilliseconds / 1000,
      controller.value.duration.inMilliseconds / 1000,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closed) {
      return;
    }
    if (state != AppLifecycleState.resumed) {
      unawaited(flush());
      unawaited(controller.pause());
    }
  }

  Future<void> dispose() async {
    if (_closed) {
      return;
    }
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    controller.removeListener(_changed);
    if (_registration != null) {
      _adapter!.unregister(_registration);
    }
    final saving = flush();
    await controller.dispose();
    await saving;
  }
}
