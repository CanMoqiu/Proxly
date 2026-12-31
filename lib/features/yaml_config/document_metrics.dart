part of '../../pages/clash_config_editor_page.dart';

@immutable
class YamlEditorLayoutMetrics {
  static const lineNumberFontSize = 12.0;
  static const lineNumberHorizontalPadding = 8.0;
  static const dividerWidth = 1.0;
  static const codeGap = 12.0;
  static const codeFontSize = 13.0;
  static const codeFontHeight = 1.46;

  final double gutterWidth;
  final double codeLeftPadding;
  final double characterWidth;

  const YamlEditorLayoutMetrics({
    required this.gutterWidth,
    required this.codeLeftPadding,
    required this.characterWidth,
  });

  factory YamlEditorLayoutMetrics.forLineCount(int lineCount) {
    final labelPainter = TextPainter(
      text: TextSpan(
        text: '${lineCount < 1 ? 1 : lineCount}',
        style: const TextStyle(
          fontSize: lineNumberFontSize,
          fontFamily: 'ProxlyMono',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final characterPainter = TextPainter(
      text: const TextSpan(
        text: ' ',
        style: TextStyle(
          fontSize: codeFontSize,
          fontFamily: 'ProxlyMono',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final gutter =
        labelPainter.width + lineNumberHorizontalPadding * 2 + dividerWidth;
    return YamlEditorLayoutMetrics(
      gutterWidth: gutter,
      codeLeftPadding: gutter + codeGap,
      characterWidth: characterPainter.width,
    );
  }
}

@immutable
class YamlDocumentLineChange {
  final int startLine;
  final int removedLineCount;
  final int addedLineCount;

  const YamlDocumentLineChange({
    required this.startLine,
    required this.removedLineCount,
    required this.addedLineCount,
  });
}

/// Maintains line boundaries without splitting the complete YAML document on
/// every keystroke. Only complete lines around the changed range are replaced.
class YamlDocumentMetricsController {
  String _text;
  final List<String> _lines;
  final List<int> _lineStarts;
  int debugLastChangedLineCount = 0;

  YamlDocumentMetricsController([String text = ''])
      : _text = text,
        _lines = text.split('\n'),
        _lineStarts = _buildLineStarts(text);

  String get text => _text;
  List<String> get lines => UnmodifiableListView(_lines);
  int get lineCount => _lines.length;

  void replaceText(String text) {
    _text = text;
    _lines
      ..clear()
      ..addAll(text.split('\n'));
    _lineStarts
      ..clear()
      ..addAll(_buildLineStarts(text));
    debugLastChangedLineCount = _lines.length;
  }

  YamlDocumentLineChange? updateText(String nextText) {
    if (nextText == _text) {
      debugLastChangedLineCount = 0;
      return null;
    }

    final oldText = _text;
    final sharedLimit = math.min(oldText.length, nextText.length);
    var prefix = 0;
    while (prefix < sharedLimit &&
        oldText.codeUnitAt(prefix) == nextText.codeUnitAt(prefix)) {
      prefix++;
    }

    var suffix = 0;
    while (suffix < sharedLimit - prefix &&
        oldText.codeUnitAt(oldText.length - suffix - 1) ==
            nextText.codeUnitAt(nextText.length - suffix - 1)) {
      suffix++;
    }

    final startOffset =
        prefix == 0 ? 0 : oldText.lastIndexOf('\n', prefix - 1) + 1;
    final oldChangedEnd = oldText.length - suffix;
    final nextChangedEnd = nextText.length - suffix;
    final oldFollowingBreak = oldText.indexOf('\n', oldChangedEnd);
    final nextFollowingBreak = nextText.indexOf('\n', nextChangedEnd);
    final oldSegmentEnd =
        oldFollowingBreak < 0 ? oldText.length : oldFollowingBreak;
    final nextSegmentEnd =
        nextFollowingBreak < 0 ? nextText.length : nextFollowingBreak;

    final startLine = _lineIndexAtOffset(startOffset);
    final oldEndLine = _lineIndexAtOffset(oldSegmentEnd);
    final removedLineCount = oldEndLine - startLine + 1;
    final replacement =
        nextText.substring(startOffset, nextSegmentEnd).split('\n');

    _lines.replaceRange(
      startLine,
      startLine + removedLineCount,
      replacement,
    );

    final replacementStarts = <int>[];
    var lineOffset = startOffset;
    for (final line in replacement) {
      replacementStarts.add(lineOffset);
      lineOffset += line.length + 1;
    }
    _lineStarts.replaceRange(
      startLine,
      startLine + removedLineCount,
      replacementStarts,
    );
    final offsetDelta = nextText.length - oldText.length;
    for (var index = startLine + replacement.length;
        index < _lineStarts.length;
        index++) {
      _lineStarts[index] += offsetDelta;
    }

    _text = nextText;
    debugLastChangedLineCount = replacement.length;
    return YamlDocumentLineChange(
      startLine: startLine,
      removedLineCount: removedLineCount,
      addedLineCount: replacement.length,
    );
  }

  int _lineIndexAtOffset(int offset) {
    var low = 0;
    var high = _lineStarts.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_lineStarts[middle] <= offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return math.max(0, low - 1);
  }

  static List<int> _buildLineStarts(String text) {
    final starts = <int>[0];
    for (var index = 0; index < text.length; index++) {
      if (text.codeUnitAt(index) == 0x0A) starts.add(index + 1);
    }
    return starts;
  }
}

class YamlDocumentWidthCache {
  final YamlDocumentMetricsController _document;
  final List<double> _widths = [];
  final SplayTreeMap<double, int> _widthIndex = SplayTreeMap();
  TextStyle? _style;
  double? _textScale;
  double _characterWidth = 0;
  int debugLastMeasuredLineCount = 0;

  YamlDocumentWidthCache({YamlDocumentMetricsController? document})
      : _document = document ?? YamlDocumentMetricsController();

  void clear() {
    _widths.clear();
    _widthIndex.clear();
    _style = null;
    _textScale = null;
    _characterWidth = 0;
    debugLastMeasuredLineCount = 0;
  }

  double update({
    required String text,
    required TextStyle style,
    required TextScaler textScaler,
    required double horizontalPadding,
  }) {
    final scale = textScaler.scale(1);
    final styleChanged = _style != style || _textScale != scale;
    if (styleChanged) {
      if (_document.text != text) _document.replaceText(text);
      _widths.clear();
      _widthIndex.clear();
      final painter = TextPainter(
        text: TextSpan(text: 'M', style: style),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      _characterWidth = painter.width;
      for (final line in _document.lines) {
        final width = _estimatedLineWidth(line);
        _widths.add(width);
        _addWidth(width);
      }
      debugLastMeasuredLineCount = _document.lineCount;
      _style = style;
      _textScale = scale;
    } else {
      final change = _document.updateText(text);
      if (change != null) {
        final removed = _widths.sublist(
          change.startLine,
          change.startLine + change.removedLineCount,
        );
        for (final width in removed) {
          _removeWidth(width);
        }
        final added = <double>[];
        final lines = _document.lines;
        for (var index = change.startLine;
            index < change.startLine + change.addedLineCount;
            index++) {
          final width = _estimatedLineWidth(lines[index]);
          added.add(width);
          _addWidth(width);
        }
        _widths.replaceRange(
          change.startLine,
          change.startLine + change.removedLineCount,
          added,
        );
        debugLastMeasuredLineCount = change.addedLineCount;
      } else {
        debugLastMeasuredLineCount = 0;
      }
    }

    final longest = _widthIndex.isEmpty ? 0.0 : _widthIndex.lastKey()!;
    return horizontalPadding + longest;
  }

  double _estimatedLineWidth(String line) {
    var columns = 0;
    for (final rune in line.runes) {
      if (rune == 0x09) {
        final remainder = columns % YamlIndentGuideModel.indentSize;
        columns += remainder == 0
            ? YamlIndentGuideModel.indentSize
            : YamlIndentGuideModel.indentSize - remainder;
      } else {
        columns += rune > 0xFF ? 2 : 1;
      }
    }
    return columns * _characterWidth;
  }

  void _addWidth(double width) {
    _widthIndex.update(width, (count) => count + 1, ifAbsent: () => 1);
  }

  void _removeWidth(double width) {
    final count = _widthIndex[width];
    if (count == null) return;
    if (count <= 1) {
      _widthIndex.remove(width);
    } else {
      _widthIndex[width] = count - 1;
    }
  }
}

class YamlDocumentHorizontalScrollController extends ScrollController {
  double _documentWidth = 0;

  double get documentWidth => _documentWidth;

  bool updateDocumentWidth(double width) {
    final nextWidth = math.max(0.0, width);
    if ((nextWidth - _documentWidth).abs() < 0.01) return false;
    _documentWidth = nextWidth;
    return true;
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _YamlDocumentHorizontalScrollPosition(
      owner: this,
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }
}

class _YamlDocumentHorizontalScrollPosition
    extends ScrollPositionWithSingleContext {
  final YamlDocumentHorizontalScrollController owner;

  _YamlDocumentHorizontalScrollPosition({
    required this.owner,
    required super.physics,
    required super.context,
    required double initialPixels,
    required super.keepScrollOffset,
    required super.oldPosition,
    required super.debugLabel,
  }) : super(initialPixels: initialPixels);

  double get _documentMaxExtent {
    if (!hasViewportDimension) return 0;
    return math.max(0, owner.documentWidth - viewportDimension);
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final nextMax = math.max(maxScrollExtent, _documentMaxExtent);
    if (hasPixels && pixels > nextMax) {
      correctPixels(nextMax);
    }
    return super.applyContentDimensions(
      minScrollExtent,
      nextMax,
    );
  }
}
