part of '../../pages/clash_config_editor_page.dart';

class YamlLineNumberPainter extends CustomPainter {
  static const _lineHeight = 13.0 * 1.46;
  static const _topPadding = 10.0;

  final int lineCount;
  final int cursorLine;
  final double verticalOffset;
  final double gutterWidth;

  final AppPalette palette;
  const YamlLineNumberPainter({
    this.palette = AppPalette.light,
    required this.lineCount,
    required this.cursorLine,
    required this.verticalOffset,
    required this.gutterWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(gutterWidth - 0.5, 0),
      Offset(gutterWidth - 0.5, size.height),
      Paint()
        ..color = palette.border
        ..strokeWidth = 1,
    );

    final first = (((verticalOffset - _topPadding) / _lineHeight).floor())
        .clamp(0, lineCount - 1)
        .toInt();
    final visibleEnd =
        ((verticalOffset + size.height) / _lineHeight).ceil() + 1;
    final last = visibleEnd.clamp(first + 1, lineCount).toInt();
    for (var index = first; index < last; index++) {
      final line = index + 1;
      final painter = TextPainter(
        text: TextSpan(
          text: '$line',
          style: TextStyle(
            fontSize: 12,
            height: 1.46,
            fontFamily: 'ProxlyMono',
            color: line == cursorLine
                ? palette.textPrimary
                : palette.textSecondary,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.right,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          gutterWidth -
              YamlEditorLayoutMetrics.lineNumberHorizontalPadding -
              YamlEditorLayoutMetrics.dividerWidth -
              painter.width,
          _topPadding + index * _lineHeight - verticalOffset,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant YamlLineNumberPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.lineCount != lineCount ||
        oldDelegate.cursorLine != cursorLine ||
        oldDelegate.verticalOffset != verticalOffset ||
        oldDelegate.gutterWidth != gutterWidth;
  }
}

// Re-Editor briefly attaches both old and new horizontal scroll views when its
// empty-document hint disappears. Paint against the newest attached position
// instead of ScrollController.offset, which requires exactly one position.
double _yamlScrollOffset(ScrollController controller) {
  for (final position in controller.positions.toList().reversed) {
    if (position.hasPixels) return position.pixels;
  }
  return 0;
}

class YamlLineNumberLayer extends StatelessWidget {
  final CodeLineEditingController controller;
  final CodeScrollController scrollController;
  final int cursorLine;
  final double gutterWidth;

  const YamlLineNumberLayer({
    super.key,
    required this.controller,
    required this.scrollController,
    required this.cursorLine,
    required this.gutterWidth,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          scrollController.horizontalScroller,
          scrollController.verticalScroller,
        ]),
        builder: (context, child) {
          final horizontal =
              _yamlScrollOffset(scrollController.horizontalScroller);
          final vertical = _yamlScrollOffset(scrollController.verticalScroller);
          return Transform.translate(
            key: const ValueKey('yaml_line_numbers_horizontal_offset'),
            offset: Offset(-horizontal, 0),
            child: CustomPaint(
              painter: YamlLineNumberPainter(
                palette: AppPalette.of(context),
                lineCount: controller.lineCount,
                cursorLine: cursorLine,
                verticalOffset: vertical,
                gutterWidth: gutterWidth,
              ),
            ),
          );
        },
      ),
    );
  }
}

@immutable
class YamlIndentGuideBlock {
  final int level;
  final int startLine;
  final int endLine;
  final int guideColumn;

  const YamlIndentGuideBlock({
    required this.level,
    required this.startLine,
    required this.endLine,
    required this.guideColumn,
  });

  bool containsLine(int line) => line >= startLine && line < endLine;
}

@immutable
class YamlIndentGuideModel {
  static const indentSize = 2;
  static const maxDepth = 64;

  final List<String> lines;
  final List<int> depths;
  final List<List<YamlIndentGuideBlock>> _blocksByLevel;

  const YamlIndentGuideModel._({
    required this.lines,
    required this.depths,
    required List<List<YamlIndentGuideBlock>> blocksByLevel,
  }) : _blocksByLevel = blocksByLevel;

  factory YamlIndentGuideModel.fromText(String text) {
    return YamlIndentGuideModel.fromLines(text.split('\n'));
  }

  factory YamlIndentGuideModel.fromLines(List<String> sourceLines) {
    final lines = List<String>.of(sourceLines, growable: false);
    final rawDepths = List<int>.filled(lines.length, -1);

    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final columns = _leadingIndentColumns(lines[lineIndex]);
      if (columns == null) continue;
      rawDepths[lineIndex] = (columns ~/ indentSize).clamp(0, maxDepth).toInt();
    }

    final previousDepths = List<int?>.filled(lines.length, null);
    final nextDepths = List<int?>.filled(lines.length, null);
    int? previous;
    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      previousDepths[lineIndex] = previous;
      if (rawDepths[lineIndex] >= 0) previous = rawDepths[lineIndex];
    }
    int? next;
    for (var lineIndex = lines.length - 1; lineIndex >= 0; lineIndex--) {
      nextDepths[lineIndex] = next;
      if (rawDepths[lineIndex] >= 0) next = rawDepths[lineIndex];
    }

    final depths = List<int>.from(rawDepths);
    for (var lineIndex = 0; lineIndex < depths.length; lineIndex++) {
      if (depths[lineIndex] >= 0) continue;
      final before = previousDepths[lineIndex];
      final after = nextDepths[lineIndex];
      depths[lineIndex] =
          before == null || after == null ? 0 : math.min(before, after);
    }

    final blocksByLevel = List.generate(
      maxDepth + 1,
      (_) => <YamlIndentGuideBlock>[],
    );
    final activeStarts = List<int?>.filled(maxDepth + 1, null);
    var previousDepth = 0;

    for (var lineIndex = 0; lineIndex < depths.length; lineIndex++) {
      final depth = depths[lineIndex];
      if (depth < previousDepth) {
        for (var level = previousDepth; level > depth; level--) {
          final startLine = activeStarts[level];
          if (startLine != null) {
            blocksByLevel[level].add(
              YamlIndentGuideBlock(
                level: level,
                startLine: startLine,
                endLine: lineIndex,
                guideColumn: level * indentSize,
              ),
            );
            activeStarts[level] = null;
          }
        }
      } else if (depth > previousDepth) {
        for (var level = previousDepth + 1; level <= depth; level++) {
          activeStarts[level] = lineIndex;
        }
      }
      previousDepth = depth;
    }

    for (var level = previousDepth; level > 0; level--) {
      final startLine = activeStarts[level];
      if (startLine != null) {
        blocksByLevel[level].add(
          YamlIndentGuideBlock(
            level: level,
            startLine: startLine,
            endLine: lines.length,
            guideColumn: level * indentSize,
          ),
        );
      }
    }

    return YamlIndentGuideModel._(
      lines: List.unmodifiable(lines),
      depths: List.unmodifiable(depths),
      blocksByLevel: List<List<YamlIndentGuideBlock>>.unmodifiable(
        blocksByLevel.map<List<YamlIndentGuideBlock>>(
          (blocks) => List<YamlIndentGuideBlock>.unmodifiable(blocks),
        ),
      ),
    );
  }

  static int? _leadingIndentColumns(String line) {
    var columns = 0;
    for (final unit in line.codeUnits) {
      if (unit == 0x20) {
        columns++;
      } else if (unit == 0x09) {
        final remainder = columns % indentSize;
        columns += remainder == 0 ? indentSize : indentSize - remainder;
      } else {
        return columns;
      }
    }
    return null;
  }

  int depthForLine(int line) {
    if (line < 0 || line >= depths.length) return 0;
    return depths[line];
  }

  List<YamlIndentGuideBlock> blocksAtLevel(int level) {
    if (level <= 0 || level >= _blocksByLevel.length) return const [];
    return _blocksByLevel[level];
  }

  Iterable<YamlIndentGuideBlock> visibleBlocks(
    int startLine,
    int endLine,
  ) sync* {
    if (startLine >= endLine) return;
    for (var level = 1; level < _blocksByLevel.length; level++) {
      final blocks = _blocksByLevel[level];
      var low = 0;
      var high = blocks.length;
      while (low < high) {
        final middle = (low + high) >> 1;
        if (blocks[middle].endLine <= startLine) {
          low = middle + 1;
        } else {
          high = middle;
        }
      }
      for (var index = low; index < blocks.length; index++) {
        final block = blocks[index];
        if (block.startLine >= endLine) break;
        yield block;
      }
    }
  }
}

class YamlIndentGuidePainter extends CustomPainter {
  static const _lineHeight = 13.0 * 1.46;
  static const _topPadding = 10.0;

  final YamlIndentGuideModel model;
  final int activeLine;
  final double horizontalOffset;
  final double verticalOffset;
  final double codeLeftPadding;
  final double characterWidth;
  final double devicePixelRatio;

  final AppPalette palette;
  const YamlIndentGuidePainter({
    this.palette = AppPalette.light,
    required this.model,
    required this.activeLine,
    required this.horizontalOffset,
    required this.verticalOffset,
    required this.codeLeftPadding,
    required this.characterWidth,
    this.devicePixelRatio = 1,
  });

  static double guideX({
    required int guideColumn,
    required double codeLeftPadding,
    required double characterWidth,
    double horizontalOffset = 0,
  }) {
    return codeLeftPadding +
        (guideColumn - YamlIndentGuideModel.indentSize) * characterWidth -
        horizontalOffset;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (model.lines.isEmpty) return;
    final first = (((verticalOffset - _topPadding) / _lineHeight).floor())
        .clamp(0, model.lines.length - 1)
        .toInt();
    final visibleEnd =
        ((verticalOffset + size.height) / _lineHeight).ceil() + 1;
    final last = visibleEnd.clamp(first + 1, model.lines.length).toInt();
    final physicalPixel = 1 / devicePixelRatio;
    final inactivePaint = Paint()
      ..color = palette.textSecondary.withValues(alpha: 0.20)
      ..strokeWidth = physicalPixel;
    final activePaint = Paint()
      ..color = palette.textSecondary.withValues(alpha: 0.58)
      ..strokeWidth = physicalPixel;
    final activeDepth = model.depthForLine(activeLine);

    for (final block in model.visibleBlocks(first, last)) {
      final rawX = guideX(
        guideColumn: block.guideColumn,
        codeLeftPadding: codeLeftPadding,
        characterWidth: characterWidth,
        horizontalOffset: horizontalOffset,
      );
      final x = (rawX * devicePixelRatio).floorToDouble() / devicePixelRatio +
          physicalPixel / 2;
      if (x < 0 || x > size.width) continue;

      final startLine = math.max(block.startLine, first);
      final endLine = math.min(block.endLine, last);
      final top = _topPadding + startLine * _lineHeight - verticalOffset;
      final bottom = _topPadding + endLine * _lineHeight - verticalOffset;
      final isActive =
          block.level == activeDepth && block.containsLine(activeLine);
      canvas.drawLine(
        Offset(x, top),
        Offset(x, bottom),
        isActive ? activePaint : inactivePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant YamlIndentGuidePainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.model != model ||
        oldDelegate.activeLine != activeLine ||
        oldDelegate.horizontalOffset != horizontalOffset ||
        oldDelegate.verticalOffset != verticalOffset ||
        oldDelegate.codeLeftPadding != codeLeftPadding ||
        oldDelegate.characterWidth != characterWidth ||
        oldDelegate.devicePixelRatio != devicePixelRatio;
  }
}

class YamlIndentGuideLayer extends StatefulWidget {
  final CodeLineEditingController controller;
  final CodeScrollController scrollController;
  final YamlEditorLayoutMetrics metrics;
  final YamlDocumentMetricsController document;

  const YamlIndentGuideLayer({
    super.key,
    required this.controller,
    required this.scrollController,
    required this.metrics,
    required this.document,
  });

  @override
  State<YamlIndentGuideLayer> createState() => _YamlIndentGuideLayerState();
}

class _YamlIndentGuideLayerState extends State<YamlIndentGuideLayer> {
  static const _backgroundAnalysisThreshold = 256 * 1024;

  late String _text;
  late YamlDocumentMetricsController _document;
  late YamlIndentGuideModel _model;
  late int _activeLine;
  Timer? _analysisTimer;
  int _analysisRevision = 0;

  @override
  void initState() {
    super.initState();
    _readController(rebuild: false);
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant YamlIndentGuideLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_handleControllerChanged);
    _readController(rebuild: false);
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void dispose() {
    _analysisRevision++;
    _analysisTimer?.cancel();
    widget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }

  void _handleControllerChanged() => _readController(rebuild: true);

  void _readController({required bool rebuild}) {
    final nextText = widget.controller.text;
    final nextActiveLine = widget.controller.selection.extentIndex
        .clamp(0, math.max(0, widget.controller.lineCount - 1))
        .toInt();
    final textChanged = !rebuild || nextText != _text;
    final activeLineChanged = !rebuild || nextActiveLine != _activeLine;
    if (!textChanged && !activeLineChanged) return;

    if (textChanged) {
      _text = nextText;
      if (!rebuild) {
        _analysisTimer?.cancel();
        _document = widget.document;
        if (_document.text != nextText) _document.replaceText(nextText);
        if (nextText.length >= _backgroundAnalysisThreshold) {
          _model = YamlIndentGuideModel.fromText('');
          _scheduleIndentAnalysis(Duration.zero);
        } else {
          _model = YamlIndentGuideModel.fromLines(_document.lines);
        }
      } else {
        _document.updateText(nextText);
        _scheduleIndentAnalysis(const Duration(milliseconds: 75));
      }
    }
    _activeLine = nextActiveLine;
    if (rebuild && mounted) setState(() {});
  }

  void _scheduleIndentAnalysis(Duration delay) {
    _analysisTimer?.cancel();
    final revision = ++_analysisRevision;
    _analysisTimer = Timer(delay, () async {
      final snapshot = List<String>.of(_document.lines, growable: false);
      final nextModel = _document.text.length >= _backgroundAnalysisThreshold
          ? await Isolate.run(() => YamlIndentGuideModel.fromLines(snapshot))
          : YamlIndentGuideModel.fromLines(snapshot);
      if (!mounted || revision != _analysisRevision) return;
      _model = nextModel;
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          widget.scrollController.horizontalScroller,
          widget.scrollController.verticalScroller,
        ]),
        builder: (context, child) {
          final horizontal =
              _yamlScrollOffset(widget.scrollController.horizontalScroller);
          final vertical =
              _yamlScrollOffset(widget.scrollController.verticalScroller);
          return CustomPaint(
            key: const ValueKey('yaml_indent_guides'),
            painter: YamlIndentGuidePainter(
              palette: AppPalette.of(context),
              model: _model,
              activeLine: _activeLine,
              horizontalOffset: horizontal,
              verticalOffset: vertical,
              codeLeftPadding: widget.metrics.codeLeftPadding,
              characterWidth: widget.metrics.characterWidth,
              devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            ),
          );
        },
      ),
    );
  }
}
