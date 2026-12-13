/// 单页阅读模式下「宽图自动切分」的虚拟页映射模型。
///
/// 纯计算、不依赖 Flutter，便于单测。
/// 当图片被判定为横向跨页大图（在 [widePages] 中登记）时，按当前翻页方向
/// 拆分为两张连续的虚拟单页：
/// - 从右往左翻页（[rtl] == true，日漫顺序）：先右半页，再左半页。
/// - 从左往右翻页（[rtl] == false）：先左半页，再右半页。
enum SplitHalf {
  full,
  left,
  right,
}

typedef SplitPageSlice = ({
  int chapterIndex,
  int imageIndex,
  SplitHalf half,
});

class SplitPageLayout {
  SplitPageLayout._(this._slices, this._chapterStarts, this.rtl);

  factory SplitPageLayout.fromPageCounts(
    List<int> pageCounts, {
    required bool rtl,
    Set<(int, int)> widePages = const {},
  }) {
    final slices = <SplitPageSlice>[];
    final starts = <int>[];
    for (var ci = 0; ci < pageCounts.length; ci++) {
      starts.add(slices.length);
      final pages = pageCounts[ci];
      for (var li = 0; li < pages; li++) {
        if (widePages.contains((ci, li))) {
          if (rtl) {
            slices.add((chapterIndex: ci, imageIndex: li, half: SplitHalf.right));
            slices.add((chapterIndex: ci, imageIndex: li, half: SplitHalf.left));
          } else {
            slices.add((chapterIndex: ci, imageIndex: li, half: SplitHalf.left));
            slices.add((chapterIndex: ci, imageIndex: li, half: SplitHalf.right));
          }
        } else {
          slices.add((chapterIndex: ci, imageIndex: li, half: SplitHalf.full));
        }
      }
    }
    return SplitPageLayout._(
      List<SplitPageSlice>.unmodifiable(slices),
      List<int>.unmodifiable(starts),
      rtl,
    );
  }

  final List<SplitPageSlice> _slices;
  final List<int> _chapterStarts;
  final bool rtl;

  int get virtualCount => _slices.length;
  int get chapterCount => _chapterStarts.length;

  /// 全局虚拟页索引 -> 对应的章节、原图索引与裁剪半边。
  SplitPageSlice sliceAt(int virtualIndex) {
    if (_slices.isEmpty) {
      return (chapterIndex: 0, imageIndex: 0, half: SplitHalf.full);
    }
    return _slices[virtualIndex.clamp(0, _slices.length - 1)];
  }

  /// 「章节索引 + 原图索引」对应的首个（或指定 [preferredHalf]）虚拟页索引。
  int virtualIndexOf(
    int chapterIndex,
    int imageIndex, {
    SplitHalf? preferredHalf,
  }) {
    if (_slices.isEmpty || _chapterStarts.isEmpty) return 0;
    final ci = chapterIndex.clamp(0, _chapterStarts.length - 1);
    final start = _chapterStarts[ci];
    final end = ci + 1 < _chapterStarts.length
        ? _chapterStarts[ci + 1]
        : _slices.length;
    int? firstMatch;
    for (var i = start; i < end; i++) {
      final slice = _slices[i];
      if (slice.imageIndex != imageIndex) continue;
      firstMatch ??= i;
      if (preferredHalf == null || slice.half == preferredHalf) {
        return i;
      }
    }
    return firstMatch ?? start;
  }

  /// 指定原图若被拆分为两页，其最后一页的半边（否则为 [SplitHalf.full]）。
  SplitHalf lastHalfFor(int chapterIndex, int imageIndex) {
    if (_slices.isEmpty || _chapterStarts.isEmpty) return SplitHalf.full;
    final ci = chapterIndex.clamp(0, _chapterStarts.length - 1);
    final start = _chapterStarts[ci];
    final end = ci + 1 < _chapterStarts.length
        ? _chapterStarts[ci + 1]
        : _slices.length;
    var last = SplitHalf.full;
    for (var i = start; i < end; i++) {
      if (_slices[i].imageIndex == imageIndex) {
        last = _slices[i].half;
      }
    }
    return last;
  }
}
