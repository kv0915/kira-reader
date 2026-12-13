import 'package:flutter_test/flutter_test.dart';
import 'package:kira/utils/split_page_layout.dart';

void main() {
  group('SplitPageLayout', () {
    test('splits wide pages left-then-right in LTR mode', () {
      final layout = SplitPageLayout.fromPageCounts(
        [3],
        rtl: false,
        widePages: {(0, 1)},
      );

      expect(layout.virtualCount, 4);
      expect(layout.sliceAt(0), (
        chapterIndex: 0,
        imageIndex: 0,
        half: SplitHalf.full,
      ));
      expect(layout.sliceAt(1), (
        chapterIndex: 0,
        imageIndex: 1,
        half: SplitHalf.left,
      ));
      expect(layout.sliceAt(2), (
        chapterIndex: 0,
        imageIndex: 1,
        half: SplitHalf.right,
      ));
      expect(layout.sliceAt(3), (
        chapterIndex: 0,
        imageIndex: 2,
        half: SplitHalf.full,
      ));

      expect(layout.virtualIndexOf(0, 1), 1);
      expect(layout.virtualIndexOf(0, 1, preferredHalf: SplitHalf.right), 2);
      expect(layout.lastHalfFor(0, 1), SplitHalf.right);
      expect(layout.lastHalfFor(0, 2), SplitHalf.full);
    });

    test('splits wide pages right-then-left in RTL mode', () {
      final layout = SplitPageLayout.fromPageCounts(
        [2, 2],
        rtl: true,
        widePages: {(0, 0), (1, 1)},
      );

      expect(layout.virtualCount, 6);
      // Chapter 0, page 0 (wide) -> right, then left
      expect(layout.sliceAt(0), (
        chapterIndex: 0,
        imageIndex: 0,
        half: SplitHalf.right,
      ));
      expect(layout.sliceAt(1), (
        chapterIndex: 0,
        imageIndex: 0,
        half: SplitHalf.left,
      ));
      // Chapter 0, page 1 (normal)
      expect(layout.sliceAt(2), (
        chapterIndex: 0,
        imageIndex: 1,
        half: SplitHalf.full,
      ));
      // Chapter 1, page 0 (normal)
      expect(layout.sliceAt(3), (
        chapterIndex: 1,
        imageIndex: 0,
        half: SplitHalf.full,
      ));
      // Chapter 1, page 1 (wide) -> right, then left
      expect(layout.sliceAt(4), (
        chapterIndex: 1,
        imageIndex: 1,
        half: SplitHalf.right,
      ));
      expect(layout.sliceAt(5), (
        chapterIndex: 1,
        imageIndex: 1,
        half: SplitHalf.left,
      ));

      expect(layout.virtualIndexOf(1, 1, preferredHalf: SplitHalf.left), 5);
      expect(layout.lastHalfFor(1, 1), SplitHalf.left);
    });
  });
}
