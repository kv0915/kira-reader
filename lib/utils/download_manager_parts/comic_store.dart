part of '../download_manager.dart';

extension DownloadManagerComicStorePart on DownloadManager {
  Map<String, dynamic> _manifestPayload() => {
    'version': DownloadManager._manifestVersion,
    'comics': _manifest.map(
      (pathWord, chapters) => MapEntry(
        pathWord,
        chapters.map(
          (chapterUuid, summary) => MapEntry(chapterUuid, summary.toJson()),
        ),
      ),
    ),
  };

  Future<void> _persistManifest() {
    final payload = jsonEncode(_manifestPayload());
    final previous = _manifestWriteTail;
    final completed = Completer<void>();
    _manifestWriteTail = completed.future;
    return () async {
      try {
        await previous;
        await _writeTextFileAtomically(_manifestFile, payload);
      } finally {
        if (!completed.isCompleted) completed.complete();
      }
    }();
  }

  Future<void> _removeDownloadedChapter(
    String pathWord,
    String chapterUuid, {
    required bool deleteFiles,
  }) async {
    final comicChapters = _manifest[pathWord];
    if (comicChapters != null) {
      comicChapters.remove(chapterUuid);
      if (comicChapters.isEmpty) {
        _manifest.remove(pathWord);
      } else {
        await _touchLocalComic(pathWord);
      }
      await _persistManifest();
    }

    if (deleteFiles) {
      final dir = _chapterDirectory(pathWord, chapterUuid);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  }

  /// 准备漫画元数据与封面。
  ///
  /// 先落盘 comic.json（尚无本地封面时封面暂用远程 URL），让下载队列立即
  /// 能显示漫画名；封面文件随后在后台下载，完成后回填本地路径。
  Future<void> _ensureComicStored(String pathWord, Comic comic) async {
    final stored = _readLocalComicInfo(pathWord);
    // _readLocalComicInfo 在封面文件缺失时会将 coverPath 置 null，
    // 因此 coverPath 非空即代表本地封面可用。
    final hasLocalCover = stored?.coverPath?.isNotEmpty ?? false;

    await _comicDirectory(pathWord).create(recursive: true);
    await _writeComicMetadata(
      pathWord,
      LocalComicInfo(
        comic: comic.copyWith(
          cover: hasLocalCover ? stored!.coverPath : comic.cover,
        ),
        coverPath: hasLocalCover ? stored!.coverPath : null,
        updatedAt: DateTime.now(),
      ),
    );
    _notifyListeners();

    if (hasLocalCover) return;

    File? coverFile;
    try {
      coverFile = await _downloadCoverIfNeeded(pathWord, comic.cover);
    } catch (e) {
      debugPrint('Download comic cover failed: $e');
      return;
    }
    if (coverFile == null) return;

    // 回填前重读元数据，避免覆盖期间 _touchLocalComic 刷新的 updatedAt。
    final refreshed = _readLocalComicInfo(pathWord);
    if (refreshed == null) return;
    await _writeComicMetadata(
      pathWord,
      LocalComicInfo(
        comic: refreshed.comic.copyWith(cover: coverFile.path),
        coverPath: coverFile.path,
        updatedAt: refreshed.updatedAt,
      ),
    );
    _notifyListeners();
  }

  Future<File?> _downloadCoverIfNeeded(String pathWord, String coverUrl) async {
    if (coverUrl.isEmpty) return null;
    final comicDir = _comicDirectory(pathWord);
    await comicDir.create(recursive: true);
    final uri = Uri.parse(coverUrl);
    final request = await _httpClient
        .getUrl(uri)
        .timeout(DownloadManager._timeout);
    final response = await request.close().timeout(DownloadManager._timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Cover download failed (${response.statusCode})',
        uri: uri,
      );
    }
    final extension = _resolveImageExtension(uri, response);
    final file = File(
      DownloadManager._joinPath([
        comicDir.path,
        '${DownloadManager._coverFileName}$extension',
      ]),
    );
    final sink = file.openWrite();
    try {
      await sink.addStream(response);
    } finally {
      await sink.close();
    }
    return file;
  }

  Future<void> _touchLocalComic(String pathWord) async {
    final info = _readLocalComicInfo(pathWord);
    if (info == null) return;
    final nextInfo = LocalComicInfo(
      comic: info.comic,
      coverPath: info.coverPath,
      updatedAt: DateTime.now(),
    );
    await _writeComicMetadata(pathWord, nextInfo);
  }

  Future<void> _writeComicMetadata(String pathWord, LocalComicInfo info) =>
      _writeSerializedText(
        _comicMetadataWriteTails,
        pathWord,
        _comicMetadataFile(pathWord),
        jsonEncode(info.toJson()),
      );

  Future<void> _writeChapterMetadata(
    String pathWord,
    String chapterUuid,
    ChapterDetail detail,
  ) => _writeSerializedText(
    _chapterMetadataWriteTails,
    _taskKey(pathWord, chapterUuid),
    _chapterMetadataFile(pathWord, chapterUuid),
    jsonEncode(detail.toDownloadJson()),
  );

  Future<void> _removeLocalComic(String pathWord) async {
    final dir = _comicDirectory(pathWord);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  LocalComicInfo? _readLocalComicInfo(String pathWord) {
    final file = _comicMetadataFile(pathWord);
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonMap({
        'value': jsonDecode(file.readAsStringSync()),
      }, 'value');
      if (decoded == null) return null;
      final info = LocalComicInfo.fromJson(decoded);
      final storedCover = info.coverPath;
      if (storedCover == null || storedCover.isEmpty) return info;
      final cover = _resolveStoredOrFallbackFile(
        storedCover,
        rootPath: _rootDirectory!.path,
        directoryPath: _comicDirectory(pathWord).path,
        fallbackCoverDir: _comicDirectory(pathWord),
      );
      return LocalComicInfo(
        comic: info.comic.copyWith(cover: cover ?? ''),
        coverPath: cover,
        updatedAt: info.updatedAt,
      );
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'downloads.read_comic',
        ),
      );
      return null;
    }
  }

  Future<void> _resetDirectory(Directory dir) async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);
  }

  String? _resolveStoredOrFallbackFile(
    String stored, {
    required String rootPath,
    required String directoryPath,
    Directory? fallbackCoverDir,
  }) {
    if (stored.isNotEmpty) {
      final resolved = DownloadedFilePath.resolve(
        stored,
        rootPath: rootPath,
        directoryPath: directoryPath,
        relocateIOSContainer: AppPlatform.isIOS,
      );
      if (resolved != null && File(resolved).existsSync()) {
        return resolved;
      }
      final base = _dirBasename(stored);
      if (base.isNotEmpty && base != '.' && base != '..') {
        final byName = DownloadManager._joinPath([directoryPath, base]);
        if (File(byName).existsSync()) {
          return byName;
        }
      }
    }
    if (fallbackCoverDir != null && fallbackCoverDir.existsSync()) {
      for (final ext in const ['.jpg', '.jpeg', '.png', '.webp', '.avif']) {
        final candidate = DownloadManager._joinPath([
          fallbackCoverDir.path,
          '${DownloadManager._coverFileName}$ext',
        ]);
        if (File(candidate).existsSync()) {
          return candidate;
        }
      }
    }
    return null;
  }

  File get _manifestFile => File(
    DownloadManager._joinPath([
      _rootDirectory!.path,
      DownloadManager._manifestFileName,
    ]),
  );

  static String _dirBasename(String dirPath) {
    final normalized = dirPath.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  static bool _isImageFileName(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.avif');
  }

  /// 扫描当前下载根目录，根据本地 `comic.json` / `chapter.json` 与图片文件
  /// 重建缺失的 `manifest.json` 索引。返回新发现并补录的章节数。
  Future<int> rebuildManifestFromDirectory() async {
    final root = _rootDirectory;
    if (root == null || !await root.exists()) return 0;

    var recovered = 0;
    await for (final comicEntity in root.list(followLinks: false)) {
      if (comicEntity is! Directory) continue;
      final pathWord = _dirBasename(comicEntity.path);
      if (pathWord.isEmpty || pathWord.startsWith('.')) continue;

      await for (final chapterEntity in comicEntity.list(followLinks: false)) {
        if (chapterEntity is! Directory) continue;
        final dirUuid = _dirBasename(chapterEntity.path);
        if (dirUuid.isEmpty || dirUuid.startsWith('.')) continue;
        final existingSummary = _manifest[pathWord]?[dirUuid];
        if (existingSummary != null && !existingSummary.isPartial) continue;

        final chapterMetaFile = File(
          DownloadManager._joinPath([
            chapterEntity.path,
            DownloadManager._chapterMetaFileName,
          ]),
        );

        DownloadedChapterSummary? summary;
        if (await chapterMetaFile.exists()) {
          try {
            final raw = await chapterMetaFile.readAsString();
            final decoded = jsonMap({'value': jsonDecode(raw)}, 'value');
            if (decoded != null) {
              final uuid = decoded['uuid']?.toString().trim();
              final chapterUuid = (uuid != null && uuid.isNotEmpty)
                  ? uuid
                  : dirUuid;
              final existingByUuid = _manifest[pathWord]?[chapterUuid];
              if (existingByUuid != null && !existingByUuid.isPartial) {
                continue;
              }
              final contents = jsonList(decoded, 'contents');
              final failed = <int>[];
              for (var i = 0; i < contents.length; i++) {
                final stored = contents[i]?.toString() ?? '';
                final resolved = _resolveStoredOrFallbackFile(
                  stored,
                  rootPath: root.path,
                  directoryPath: chapterEntity.path,
                );
                if (resolved == null) {
                  failed.add(i);
                }
              }
              final savedAt = (await chapterMetaFile.stat()).modified;
              summary = DownloadedChapterSummary(
                chapterUuid: chapterUuid,
                chapterName: decoded['name']?.toString() ?? chapterUuid,
                chapterIndex: decoded['index'] is int
                    ? decoded['index'] as int
                    : int.tryParse(decoded['index']?.toString() ?? '') ?? 0,
                chapterOrder: decoded['ordered'] is int
                    ? decoded['ordered'] as int
                    : int.tryParse(decoded['ordered']?.toString() ?? '') ?? 0,
                pageCount: contents.length,
                savedAt: savedAt,
                failedIndices: failed,
              );
            }
          } catch (e, st) {
            unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
          }
        }

        if (summary == null) {
          var imageCount = 0;
          await for (final f in chapterEntity.list(followLinks: false)) {
            if (f is File && _isImageFileName(_dirBasename(f.path))) {
              imageCount++;
            }
          }
          if (imageCount > 0) {
            summary = DownloadedChapterSummary(
              chapterUuid: dirUuid,
              chapterName: dirUuid,
              pageCount: imageCount,
              savedAt: (await chapterEntity.stat()).modified,
            );
          }
        }

        if (summary != null) {
          _manifest.putIfAbsent(pathWord, () => {})[summary.chapterUuid] =
              summary;
          recovered++;
        }
      }
    }

    if (recovered > 0) {
      await _persistManifest();
      _notifyListeners();
    }
    return recovered;
  }

  Directory _comicDirectory(String pathWord) {
    return Directory(
      DownloadManager._joinPath([
        _rootDirectory!.path,
        DownloadManager._safePathSegment(pathWord),
      ]),
    );
  }

  File _comicMetadataFile(String pathWord) {
    return File(
      DownloadManager._joinPath([
        _comicDirectory(pathWord).path,
        DownloadManager._comicMetaFileName,
      ]),
    );
  }

  Directory _chapterDirectory(String pathWord, String chapterUuid) {
    return Directory(
      DownloadManager._joinPath([
        _comicDirectory(pathWord).path,
        DownloadManager._safePathSegment(chapterUuid),
      ]),
    );
  }

  File _chapterMetadataFile(String pathWord, String chapterUuid) {
    return File(
      DownloadManager._joinPath([
        _chapterDirectory(pathWord, chapterUuid).path,
        DownloadManager._chapterMetaFileName,
      ]),
    );
  }
}
