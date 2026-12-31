import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:xml/xml.dart';

import 'book.dart';
import 'guapu_codec.dart';
import 'records.dart';

class GuapuOptions {
  final bool hide;
  final bool showSpouses;
  final bool showNotes;
  final int noteMaxChars;

  const GuapuOptions({
    this.hide = false,
    this.showSpouses = false,
    this.showNotes = true,
    this.noteMaxChars = 36,
  });

  Map<String, dynamic> toJson() => {
        'showSpouses': showSpouses,
        'showNotes': showNotes,
      };
}

String formatVerticalNote(String raw, {int maxChars = 36}) {
  var body = raw
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (body.isEmpty) return '';

  bool hasBalancedOuterParens(String s, String open, String close) {
    if (!s.startsWith(open) || !s.endsWith(close) || s.length < 2) return false;
    var depth = 0;
    for (int i = 0; i < s.length; i++) {
      final ch = s[i];
      if (ch == open) {
        depth++;
      } else if (ch == close) {
        depth--;
        if (depth == 0 && i < s.length - 1) return false;
      }
    }
    return depth == 0;
  }

  for (final pair in const [('（', '）'), ('(', ')'), ('︵', '︶')]) {
    if (hasBalancedOuterParens(body, pair.$1, pair.$2)) {
      body = body.substring(1, body.length - 1).trim();
      break;
    }
  }
  if (body.isEmpty) return '';

  final chars = body.characters;
  if (chars.length > maxChars) {
    body = '${chars.take(maxChars)}…';
  }
  body = body
      .replaceAll('（', '︵')
      .replaceAll('(', '︵')
      .replaceAll('）', '︶')
      .replaceAll(')', '︶');
  return '︵$body︶';
}

List<String> formatGenerationPoem(String raw) {
  final cleaned = raw.replaceAll('\r', '').trim();
  if (cleaned.isEmpty) return const [];
  if (cleaned.contains('\n') || RegExp(r'[\s，。、,]').hasMatch(cleaned)) {
    return cleaned
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }
  final chars = cleaned.characters.toList();
  final groupSize = (chars.length % 5 == 0 || chars.length % 4 != 0) ? 5 : 4;
  final groups = <String>[];
  for (int i = 0; i < chars.length; i += groupSize) {
    groups.add(chars.skip(i).take(groupSize).join());
  }
  final lines = <String>[];
  for (int i = 0; i < groups.length; i += 2) {
    if (i + 1 < groups.length) {
      lines.add('${groups[i]}  ${groups[i + 1]}');
    } else {
      lines.add(groups[i]);
    }
  }
  return lines;
}

class GuapuNode {
  final Person person;
  final String displayName;
  final String displayNote;
  final List<String> spouseLabels;
  final int row;
  final int generation;
  final List<GuapuNode> children = [];

  double x = 0;
  double top = 0;
  double nameHeight = 0;
  double noteHeight = 0;
  double spouseHeight = 0;
  double slotWidth = 0;
  double subtreeWidth = 0;

  GuapuNode({
    required this.person,
    required this.displayName,
    required this.displayNote,
    required this.spouseLabels,
    required this.row,
    required this.generation,
  });

  double get nameBottom => top + max(nameHeight, spouseHeight);
  double get bottom => top + max(nameHeight + noteHeight, spouseHeight);
}

class GuapuRow {
  final int rowIndex;
  final int level;
  final int generation;
  final String label;
  final double top;
  final double bottom;
  final double labelCenterY;
  final bool showRightLabel;

  const GuapuRow({
    required this.rowIndex,
    required this.level,
    required this.generation,
    required this.label,
    required this.top,
    required this.bottom,
    required this.labelCenterY,
    required this.showRightLabel,
  });
}

class GuapuHeader {
  final String title;
  final String origins;
  final String poemHeading;
  final List<String> poemLines;
  final List<double> poemLineTops;
  final List<double> poemLineHeights;
  final Rect titleRect;
  final Rect? originsRect;
  final Rect? poemRect;
  final double headerBottom;

  const GuapuHeader({
    required this.title,
    required this.origins,
    required this.poemHeading,
    required this.poemLines,
    required this.poemLineTops,
    required this.poemLineHeights,
    required this.titleRect,
    required this.originsRect,
    required this.poemRect,
    required this.headerBottom,
  });
}

class GuapuLayout {
  static const double outerPadX = 64.0;
  static const double outerPadTop = 44.0;
  static const double outerPadBottom = 60.0;
  static const double titleFontSize = 52.0;
  static const double titleHeight = 66.0;
  static const double originsFontSize = 23.0;
  static const double originsLineHeight = 38.0;
  static const double poemFontSize = 24.0;
  static const double poemLineHeight = 40.0;
  static const double rightLabelFontSize = 23.0;
  static const double nameFontSize = 20.0;
  static const double nameCharStep = 23.5;
  static const double noteFontSize = 16.5;
  static const double noteCharStep = 19.5;
  static const double noteTopGap = 6.0;
  static const double spouseFontSize = 14.0;
  static const double spouseCharStep = 17.0;
  static const double spouseColWidth = 22.0;
  static const double baseColWidth = 42.0;
  static const double siblingGap = 4.0;
  static const double rowGap = 38.0;
  static const double rightColGap = 28.0;
  static const double rightColWidth = 92.0;

  final Book book;
  final GuapuOptions options;
  late final GuapuHeader header;
  final List<GuapuNode> roots = [];
  final List<GuapuNode> allNodes = [];
  final List<GuapuRow> rows = [];
  late final Size size;
  late final double rightLabelX;

  GuapuLayout(this.book, {this.options = const GuapuOptions()}) {
    if (book.people.isEmpty) {
      throw const FormatException('请先添加成员');
    }
    _build();
  }

  bool _isPrivate(Person p) => options.hide && p.info['state'] != '已故';

  void _build() {
    final peopleMap = {for (final p in book.people) p.id: p};
    final orderedIds = book.people.map((p) => p.id).toList();
    final initialIndex = {for (final (i, id) in orderedIds.indexed) id: i};

    int rankOf(String id) =>
        int.tryParse(peopleMap[id]!.info['order'] ?? '') ?? 999999;

    int compareIds(String a, String b) {
      final ra = rankOf(a), rb = rankOf(b);
      if (ra != rb) return ra.compareTo(rb);
      return initialIndex[a]!.compareTo(initialIndex[b]!);
    }

    orderedIds.sort(compareIds);

    final parentsOf = <String, List<String>>{};
    final childrenOf = <String, List<String>>{};
    final peersOf = <String, Set<String>>{};
    final directSpousesOf = <String, List<String>>{};

    void addPeer(String a, String b) {
      (peersOf[a] ??= {}).add(b);
      (peersOf[b] ??= {}).add(a);
    }

    for (final (a, b, type) in book.links) {
      if (!peopleMap.containsKey(a) || !peopleMap.containsKey(b)) continue;
      if (type == 0) {
        addPeer(a, b);
        (directSpousesOf[a] ??= []).add(b);
        (directSpousesOf[b] ??= []).add(a);
      } else {
        (parentsOf[b] ??= []).add(a);
        (childrenOf[a] ??= []).add(b);
      }
    }

    // Co-parents also belong to the same couple/parent group.
    for (final group in parentsOf.values) {
      for (final id in group.skip(1)) {
        addPeer(group.first, id);
      }
    }

    final predominantSurname = _inferPredominantSurname(book.people);

    int rootPriority(String a, String b) {
      final pa = peopleMap[a]!, pb = peopleMap[b]!;
      final sa = _matchesSurname(pa.name, predominantSurname) ? 0 : 1;
      final sb = _matchesSurname(pb.name, predominantSurname) ? 0 : 1;
      if (sa != sb) return sa.compareTo(sb);
      final ga = pa.info['gender'] == '男' ? 0 : 1;
      final gb = pb.info['gender'] == '男' ? 0 : 1;
      if (ga != gb) return ga.compareTo(gb);
      return compareIds(a, b);
    }

    // Partition into connected spouse/co-parent components and pick primary nodes.
    final visited = <String>{};
    final keptIds = <String>{};
    final foldedInto = <String, String>{}; // foldedSpouseId -> hostPrimaryId
    final attachedSpouses = <String, List<Person>>{};

    for (final startId in orderedIds) {
      if (!visited.add(startId)) continue;
      final component = <String>[startId];
      for (int i = 0; i < component.length; i++) {
        for (final peer in peersOf[component[i]] ?? const <String>{}) {
          if (visited.add(peer)) {
            component.add(peer);
          }
        }
      }
      component.sort(compareIds);

      final withParents =
          component.where((id) => (parentsOf[id]?.isNotEmpty ?? false)).toList();
      final kept = <String>[];
      if (withParents.isNotEmpty) {
        kept.addAll(withParents);
      } else {
        final sorted = List<String>.of(component)..sort(rootPriority);
        kept.add(sorted.first);
      }
      keptIds.addAll(kept);

      final keptSet = kept.toSet();
      for (final id in component) {
        if (keptSet.contains(id)) continue;
        // Pick the closest kept partner: direct spouse > co-parent > first kept.
        String host = kept.first;
        final direct = (directSpousesOf[id] ?? const <String>[])
            .where(keptSet.contains)
            .toList();
        if (direct.isNotEmpty) {
          direct.sort(compareIds);
          host = direct.first;
        } else {
          final coParents = <String>[];
          for (final childId in childrenOf[id] ?? const <String>[]) {
            for (final pId in parentsOf[childId] ?? const <String>[]) {
              if (keptSet.contains(pId) && !coParents.contains(pId)) {
                coParents.add(pId);
              }
            }
          }
          if (coParents.isNotEmpty) {
            coParents.sort(compareIds);
            host = coParents.first;
          }
        }
        foldedInto[id] = host;
        (attachedSpouses[host] ??= []).add(peopleMap[id]!);
      }
    }

    final minLevel = book.people.map((p) => p.level).reduce(min);
    final maxLevel = book.people.map((p) => p.level).reduce(max);
    final offset = book.offset;

    // Build GuapuNode for every kept primary member.
    final nodeMap = <String, GuapuNode>{};
    for (final id in orderedIds) {
      if (!keptIds.contains(id)) continue;
      final p = peopleMap[id]!;
      final priv = _isPrivate(p);
      final displayName = priv ? '隐私成员' : p.name;
      final displayNote = (options.showNotes && !priv && p.note.trim().isNotEmpty)
          ? formatVerticalNote(p.note, maxChars: options.noteMaxChars)
          : '';
      final spouseLabels = <String>[];
      if (options.showSpouses && !priv) {
        for (final sp in attachedSpouses[id] ?? const <Person>[]) {
          if (!_isPrivate(sp)) {
            spouseLabels.add('配${sp.name}');
          }
        }
      }
      final node = GuapuNode(
        person: p,
        displayName: displayName,
        displayNote: displayNote,
        spouseLabels: spouseLabels,
        row: p.level - minLevel,
        generation: p.level + offset,
      );
      final nameChars = displayName.characters.length;
      final nameSlots = nameChars == 2 ? 3 : max(1, nameChars);
      node.nameHeight = nameSlots * nameCharStep;
      node.noteHeight = displayNote.isEmpty
          ? 0.0
          : noteTopGap + displayNote.characters.length * noteCharStep;
      node.spouseHeight = spouseLabels.isEmpty
          ? 0.0
          : spouseLabels
              .map((s) => s.characters.length * spouseCharStep)
              .reduce(max);
      node.slotWidth =
          baseColWidth + 2 * spouseLabels.length * spouseColWidth + siblingGap;
      nodeMap[id] = node;
    }

    // Attach each kept member to at most ONE canonical kept parent.
    for (final id in orderedIds) {
      final node = nodeMap[id];
      if (node == null) continue;
      final rawParents = parentsOf[id] ?? const <String>[];
      final candidateParents = <String>[];
      for (final pId in rawParents) {
        final resolved = nodeMap.containsKey(pId) ? pId : foldedInto[pId];
        if (resolved != null &&
            nodeMap.containsKey(resolved) &&
            !candidateParents.contains(resolved)) {
          candidateParents.add(resolved);
        }
      }
      if (candidateParents.isEmpty) {
        roots.add(node);
      } else {
        candidateParents.sort((a, b) {
          final ga = peopleMap[a]!.info['gender'] == '男' ? 0 : 1;
          final gb = peopleMap[b]!.info['gender'] == '男' ? 0 : 1;
          if (ga != gb) return ga.compareTo(gb);
          return compareIds(a, b);
        });
        nodeMap[candidateParents.first]!.children.add(node);
      }
    }

    // Sort roots and every children list by sibling order.
    roots.sort((a, b) => compareIds(a.person.id, b.person.id));
    void collectAndSort(GuapuNode n) {
      allNodes.add(n);
      n.children.sort((a, b) => compareIds(a.person.id, b.person.id));
      for (final c in n.children) {
        collectAndSort(c);
      }
    }

    for (final r in roots) {
      collectAndSort(r);
    }

    // Measure subtree widths bottom-up.
    double measure(GuapuNode n) {
      if (n.children.isEmpty) {
        return n.subtreeWidth = n.slotWidth;
      }
      final childrenSum =
          n.children.fold<double>(0, (sum, c) => sum + measure(c));
      return n.subtreeWidth = max(n.slotWidth, childrenSum);
    }

    final rawTreeWidth =
        roots.fold<double>(0, (sum, r) => sum + measure(r));

    // Resolve header text.
    final origins = _resolveOrigins();
    final poemLines = formatGenerationPoem(book.meta['words'] ?? '');
    final poemHeading = poemLines.isEmpty
        ? ''
        : (predominantSurname.isNotEmpty
            ? '$predominantSurname氏字辈：'
            : '字辈：');

    final hasHeaderSides = origins.isNotEmpty || poemLines.isNotEmpty;
    final minContentWidth = hasHeaderSides ? 760.0 : 320.0;
    final treeAreaWidth = max(rawTreeWidth, minContentWidth);
    final canvasWidth =
        outerPadX + treeAreaWidth + rightColGap + rightColWidth + outerPadX;
    rightLabelX =
        outerPadX + treeAreaWidth + rightColGap + rightColWidth / 2;

    // Assign X coordinates (center tree horizontally inside treeAreaWidth).
    final treeStartX = outerPadX + (treeAreaWidth - rawTreeWidth) / 2;
    void placeX(GuapuNode n, double left) {
      if (n.children.isEmpty) {
        n.x = left + n.subtreeWidth / 2;
        return;
      }
      final childrenSum =
          n.children.fold<double>(0, (s, c) => s + c.subtreeWidth);
      var cx = left + (n.subtreeWidth - childrenSum) / 2;
      for (final c in n.children) {
        placeX(c, cx);
        cx += c.subtreeWidth;
      }
      n.x = (n.children.first.x + n.children.last.x) / 2;
    }

    var rootX = treeStartX;
    for (final r in roots) {
      placeX(r, rootX);
      rootX += r.subtreeWidth;
    }

    // Layout header blocks (title, left origins, right poem).
    final contentLeft = outerPadX;
    final contentRight = canvasWidth - outerPadX;
    final contentWidth = contentRight - contentLeft;
    final titleRect = Rect.fromLTWH(
      contentLeft,
      outerPadTop,
      contentWidth,
      titleHeight,
    );

    Rect? originsRect;
    Rect? poemRect;
    final poemLineTops = <double>[];
    final poemLineHeights = <double>[];
    final blocksTop = titleRect.bottom + 20.0;

    final headingWidth = poemLines.isEmpty
        ? 0.0
        : _estimateTextWidth(poemHeading, poemFontSize) + 8.0;
    final maxVerseWidth = poemLines.isEmpty
        ? 0.0
        : poemLines
            .map((l) => _estimateTextWidth(l, poemFontSize))
            .reduce(max);
    final idealPoemW = poemLines.isEmpty ? 0.0 : headingWidth + maxVerseWidth + 24.0;
    final idealOriginsW =
        origins.isEmpty ? 0.0 : min(620.0, max(320.0, contentWidth * 0.36));

    final stackHeader = origins.isNotEmpty &&
        poemLines.isNotEmpty &&
        (idealOriginsW + idealPoemW + 40.0 > contentWidth);

    if (origins.isNotEmpty) {
      final w = stackHeader ? contentWidth : idealOriginsW;
      final h = _measureParagraphHeight(
        formatOriginsText(origins),
        w,
        originsFontSize,
        originsLineHeight,
      );
      originsRect = Rect.fromLTWH(contentLeft, blocksTop, w, h);
    }

    if (poemLines.isNotEmpty) {
      final maxPoemW = stackHeader
          ? contentWidth
          : min(contentWidth - (originsRect != null ? idealOriginsW + 40.0 : 0.0),
              max(idealPoemW, contentWidth * 0.42));
      final poemW = min(maxPoemW, idealPoemW);
      final maxVerseW = max(80.0, poemW - headingWidth - 4.0);

      final relTops = <double>[];
      var cursorPoemY = 0.0;
      for (final line in poemLines) {
        final lh = _measureParagraphHeight(
          line,
          maxVerseW,
          poemFontSize,
          poemLineHeight,
          padding: 0.0,
        );
        relTops.add(cursorPoemY);
        poemLineHeights.add(lh);
        cursorPoemY += lh;
      }
      final poemH = cursorPoemY + 8.0;
      if (stackHeader && originsRect != null) {
        final pTop = originsRect.bottom + 16.0;
        poemRect = Rect.fromLTWH(contentLeft, pTop, poemW, poemH);
        for (final dy in relTops) {
          poemLineTops.add(pTop + dy);
        }
      } else {
        final rightEdge = contentRight - 36.0;
        final pTop = originsRect != null
            ? blocksTop + max(0.0, (originsRect.height - poemH) * 0.35)
            : blocksTop;
        poemRect = Rect.fromLTWH(
          max(contentLeft, rightEdge - poemW),
          pTop,
          poemW,
          poemH,
        );
        for (final dy in relTops) {
          poemLineTops.add(pTop + dy);
        }
      }
    }

    final headerBottom = [
      titleRect.bottom + 18.0,
      if (originsRect != null) originsRect.bottom,
      if (poemRect != null) poemRect.bottom,
    ].reduce(max);

    header = GuapuHeader(
      title: book.title,
      origins: origins,
      poemHeading: poemHeading,
      poemLines: poemLines,
      poemLineTops: poemLineTops,
      poemLineHeights: poemLineHeights,
      titleRect: titleRect,
      originsRect: originsRect,
      poemRect: poemRect,
      headerBottom: headerBottom,
    );

    // Group nodes by generation row and compute row heights.
    final rowCount = maxLevel - minLevel + 1;
    final nodesByRow = List.generate(rowCount, (_) => <GuapuNode>[]);
    for (final n in allNodes) {
      nodesByRow[n.row].add(n);
    }

    final rowHeights = List<double>.filled(rowCount, 3 * nameCharStep);
    for (int r = 0; r < rowCount; r++) {
      var h = 3 * nameCharStep;
      for (final n in nodesByRow[r]) {
        final baseH = max(n.nameHeight, n.spouseHeight);
        if (baseH > h) h = baseH;
        // Non-leaf notes push row bottom so crossbar never collides with text.
        if (n.children.isNotEmpty) {
          final totalH = max(n.nameHeight + n.noteHeight, n.spouseHeight);
          if (totalH > h) h = totalH;
        }
      }
      rowHeights[r] = h;
    }

    // Decide row 0 top: nest single root between flanking header blocks when clear.
    double row0Top = headerBottom + 28.0;
    if (roots.length == 1 &&
        roots.first.row == 0 &&
        (originsRect != null || poemRect != null)) {
      final root = roots.first;
      final rootLeft = root.x - root.slotWidth / 2;
      final rootRight = root.x + root.slotWidth / 2;
      final leftClear =
          originsRect == null || originsRect.right + 36.0 <= rootLeft;
      final rightClear =
          poemRect == null || rootRight + 36.0 <= poemRect.left;
      if (leftClear && rightClear) {
        row0Top = max(titleRect.bottom + 24.0, headerBottom - rowHeights[0] + 6.0);
      }
    }

    // Assign row top/bottom coordinates and node Y positions.
    var cursorY = row0Top;
    for (int r = 0; r < rowCount; r++) {
      final level = minLevel + r;
      final generation = level + offset;
      final top = cursorY;
      final bottom = top + rowHeights[r];
      for (final n in nodesByRow[r]) {
        n.top = top;
      }
      final label = _resolveRowLabel(level, generation, nodesByRow[r]);
      final showRightLabel =
          poemRect == null || top >= poemRect.bottom + 8.0;
      rows.add(
        GuapuRow(
          rowIndex: r,
          level: level,
          generation: generation,
          label: '($label)',
          top: top,
          bottom: bottom,
          labelCenterY: top + min(rowHeights[r], 3 * nameCharStep) / 2,
          showRightLabel: showRightLabel,
        ),
      );
      final gap = r == 0 && row0Top < headerBottom
          ? max(rowGap, (headerBottom - bottom) + rowGap)
          : rowGap;
      cursorY = bottom + gap;
    }

    final maxNodeBottom =
        allNodes.map((n) => n.bottom).reduce(max);
    final contentBottom = max(rows.last.bottom, maxNodeBottom);
    size = Size(canvasWidth, contentBottom + outerPadBottom);
  }

  String _resolveOrigins() {
    final direct = (book.meta['origins'] ?? '').trim();
    if (direct.isNotEmpty) return direct;
    try {
      final prefaces = records(book, 'archive:族谱序言');
      for (final item in prefaces) {
        final text = (item['text'] ?? '').trim();
        if (text.isNotEmpty) return text;
      }
    } catch (_) {}
    return '';
  }

  String _resolveRowLabel(int level, int generation, List<GuapuNode> rowNodes) {
    final fromPoem = book.wordFor(level).trim();
    if (fromPoem.isNotEmpty) return fromPoem;
    final counts = <String, int>{};
    for (final n in rowNodes) {
      final w = (n.person.info['word'] ?? '').trim();
      if (w.isNotEmpty) {
        counts[w] = (counts[w] ?? 0) + 1;
      }
    }
    if (counts.isNotEmpty) {
      final sorted = counts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return sorted.first.key;
    }
    return '第$generation世';
  }

  static String _inferPredominantSurname(List<Person> people) {
    final counts = <String, int>{};
    for (final p in people) {
      final chars = p.name.trim().characters.toList();
      if (chars.length >= 2) {
        final first = chars.first;
        counts[first] = (counts[first] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return '';
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (sorted.first.value * 2 >= people.length) {
      return sorted.first.key;
    }
    return '';
  }

  static bool _matchesSurname(String name, String surname) =>
      surname.isNotEmpty && name.trim().startsWith(surname);

  static String formatOriginsText(String raw) => raw
      .replaceAll('\r', '')
      .split('\n')
      .map((line) => line.trim().isEmpty ? '' : '　　${line.trim()}')
      .join('\n');

  static double _estimateTextWidth(String text, double fontSize) {
    double w = 0;
    for (final rune in text.runes) {
      w += rune > 127 ? fontSize * 1.04 : fontSize * 0.65;
    }
    return w;
  }

  static double _measureParagraphHeight(
    String text,
    double maxWidth,
    double fontSize,
    double lineHeight, {
    double padding = 8.0,
  }) {
    final paragraphs = text.replaceAll('\r', '').split('\n');
    int totalLines = 0;
    for (final para in paragraphs) {
      if (para.isEmpty) {
        totalLines++;
        continue;
      }
      double lineW = 0;
      int lines = 1;
      for (final rune in para.runes) {
        final cw = rune > 127 ? fontSize * 1.04 : fontSize * 0.65;
        if (lineW + cw > maxWidth && lineW > 0) {
          lines++;
          lineW = cw;
        } else {
          lineW += cw;
        }
      }
      totalLines += lines;
    }
    return max(1, totalLines) * lineHeight + padding;
  }
}

class GuapuRenderer {
  static const Color paperColor = Color(0xFFFAF7EE);
  static const Color titleInk = Color(0xFF1A1815);
  static const Color primaryInk = Color(0xFF231F1B);
  static const Color lineInk = Color(0xFF2B2622);
  static const Color spouseInk = Color(0xFF5A5248);
  static const List<String> _serifFallback = [
    'STKaiTi',
    'KaiTi',
    'Songti SC',
    'Noto Serif CJK SC',
    'STSong',
    'SimSun',
    'serif',
  ];

  final Book book;
  final GuapuOptions options;
  late final GuapuLayout layout;

  GuapuRenderer(this.book, {this.options = const GuapuOptions()}) {
    layout = GuapuLayout(book, options: options);
  }

  TextStyle _style(
    double size, {
    Color color = primaryInk,
    FontWeight weight = FontWeight.normal,
    double height = 1.2,
    double? letterSpacing,
  }) =>
      TextStyle(
        fontFamily: 'serif',
        fontFamilyFallback: _serifFallback,
        fontSize: size,
        color: color,
        fontWeight: weight,
        height: height,
        letterSpacing: letterSpacing,
      );

  void _paintCenteredChar(
    Canvas canvas,
    String ch,
    double centerX,
    double topY,
    double fontSize, {
    Color color = primaryInk,
    FontWeight weight = FontWeight.normal,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: ch,
        style: _style(fontSize, color: color, weight: weight, height: 1.05),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout();
    tp.paint(canvas, Offset(centerX - tp.width / 2, topY));
    tp.dispose();
  }

  void paint(Canvas canvas) {
    final size = layout.size;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = paperColor,
    );

    _paintHeader(canvas);
    _paintConnectors(canvas);
    _paintNodes(canvas);
    _paintRightLabels(canvas);
  }

  void _paintHeader(Canvas canvas) {
    final h = layout.header;

    // Centered bold title.
    final titleTp = TextPainter(
      text: TextSpan(
        text: h.title,
        style: _style(
          GuapuLayout.titleFontSize,
          color: titleInk,
          weight: FontWeight.w700,
          letterSpacing: 10.0,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 1,
      ellipsis: '…',
    )..layout(minWidth: h.titleRect.width, maxWidth: h.titleRect.width);
    titleTp.paint(canvas, h.titleRect.topLeft);
    titleTp.dispose();

    // Top-left clan origin / preface block.
    if (h.originsRect != null && h.origins.isNotEmpty) {
      final rect = h.originsRect!;
      final indented = GuapuLayout.formatOriginsText(h.origins);
      final tp = TextPainter(
        text: TextSpan(
          text: indented,
          style: _style(
            GuapuLayout.originsFontSize,
            color: primaryInk,
            height: 1.6,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.left,
      )..layout(maxWidth: rect.width);
      tp.paint(canvas, rect.topLeft);
      tp.dispose();
    }

    // Top-right generation poem block.
    if (h.poemRect != null && h.poemLines.isNotEmpty) {
      final rect = h.poemRect!;
      final headingTp = TextPainter(
        text: TextSpan(
          text: h.poemHeading,
          style: _style(GuapuLayout.poemFontSize, color: primaryInk, height: 1.3),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      headingTp.paint(canvas, rect.topLeft);
      final versesLeft = rect.left + headingTp.width + 4.0;
      headingTp.dispose();

      final maxVerseW = max(80.0, rect.right - versesLeft);
      for (final (i, line) in h.poemLines.indexed) {
        final lineTp = TextPainter(
          text: TextSpan(
            text: line,
            style: _style(GuapuLayout.poemFontSize, color: primaryInk, height: 1.3),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: maxVerseW);
        lineTp.paint(
          canvas,
          Offset(versesLeft, h.poemLineTops[i]),
        );
        lineTp.dispose();
      }
    }
  }

  void _paintConnectors(Canvas canvas) {
    final pen = Paint()
      ..color = lineInk
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;

    for (final parent in layout.allNodes) {
      if (parent.children.isEmpty) continue;
      final startY = parent.bottom + 5.0;
      final minChildTop =
          parent.children.map((c) => c.top).reduce(min) - 5.0;

      if (parent.children.length == 1 &&
          (parent.children.single.x - parent.x).abs() < 0.5) {
        canvas.drawLine(
          Offset(parent.x, startY),
          Offset(parent.x, minChildTop),
          pen,
        );
        continue;
      }

      final safeTop = parent.row == 0 && parent.top < layout.header.headerBottom
          ? max(startY + 6.0, layout.header.headerBottom + 6.0)
          : startY;
      final crossY = min(
        minChildTop - 8.0,
        max(safeTop + 4.0, (safeTop + minChildTop) / 2),
      );
      canvas.drawLine(
        Offset(parent.x, startY),
        Offset(parent.x, crossY),
        pen,
      );
      final leftX = min(parent.x, parent.children.first.x);
      final rightX = max(parent.x, parent.children.last.x);
      canvas.drawLine(Offset(leftX, crossY), Offset(rightX, crossY), pen);
      for (final child in parent.children) {
        canvas.drawLine(
          Offset(child.x, crossY),
          Offset(child.x, child.top - 5.0),
          pen,
        );
      }
    }
  }

  void _paintNodes(Canvas canvas) {
    for (final node in layout.allNodes) {
      final chars = node.displayName.characters.toList();
      if (chars.length == 2) {
        // Stretch 2-char name across 3-char vertical height (e.g., 刘  磊).
        _paintCenteredChar(
          canvas,
          chars[0],
          node.x,
          node.top,
          GuapuLayout.nameFontSize,
          color: titleInk,
        );
        _paintCenteredChar(
          canvas,
          chars[1],
          node.x,
          node.top + 2 * GuapuLayout.nameCharStep,
          GuapuLayout.nameFontSize,
          color: titleInk,
        );
      } else {
        for (final (i, ch) in chars.indexed) {
          _paintCenteredChar(
            canvas,
            ch,
            node.x,
            node.top + i * GuapuLayout.nameCharStep,
            GuapuLayout.nameFontSize,
            color: titleInk,
          );
        }
      }

      if (node.displayNote.isNotEmpty) {
        final noteTop = node.top + node.nameHeight + GuapuLayout.noteTopGap;
        for (final (i, ch) in node.displayNote.characters.indexed) {
          _paintCenteredChar(
            canvas,
            ch,
            node.x,
            noteTop + i * GuapuLayout.noteCharStep,
            GuapuLayout.noteFontSize,
            color: primaryInk,
          );
        }
      }

      for (final (idx, spouse) in node.spouseLabels.indexed) {
        final sx = node.x - 19.0 - idx * GuapuLayout.spouseColWidth;
        for (final (i, ch) in spouse.characters.indexed) {
          _paintCenteredChar(
            canvas,
            ch,
            sx,
            node.top + 2.0 + i * GuapuLayout.spouseCharStep,
            GuapuLayout.spouseFontSize,
            color: spouseInk,
          );
        }
      }
    }
  }

  void _paintRightLabels(Canvas canvas) {
    for (final row in layout.rows) {
      if (!row.showRightLabel) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: row.label,
          style: _style(
            GuapuLayout.rightLabelFontSize,
            color: primaryInk,
            height: 1.1,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout();
      tp.paint(
        canvas,
        Offset(layout.rightLabelX - tp.width / 2, row.labelCenterY - tp.height / 2),
      );
      tp.dispose();
    }
  }

  Future<Uint8List> _rasterRawPng() async {
    final s = layout.size;
    final scale = min(
      2.5,
      min(
        12000.0 / s.longestSide,
        sqrt(16000000.0 / (s.width * s.height)),
      ),
    );
    if (scale < 0.75) {
      throw const FormatException('全图过大，请先选择房支导出');
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    paint(canvas);
    final pic = recorder.endRecording();
    final image = await pic.toImage(
      (s.width * scale).ceil(),
      (s.height * scale).ceil(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    pic.dispose();
    return data!.buffer.asUint8List();
  }

  Future<Uint8List> renderPng({String? backupJson}) async {
    final rawPng = await _rasterRawPng();
    if (options.hide || backupJson == null) {
      return rawPng;
    }
    final envelope = GuapuCodec.encodeEnvelope(
      backupJson,
      options: options.toJson(),
    );
    return GuapuCodec.embedInPng(rawPng, envelope);
  }

  Future<Uint8List> renderPdf({String? backupJson}) async {
    final rawPng = await _rasterRawPng();
    final longest = layout.size.longestSide;
    final pageLongest = (longest * 0.72).clamp(595.0, 14000.0);
    final ratio = pageLongest / longest;
    final pageFormat = PdfPageFormat(
      layout.size.width * ratio,
      layout.size.height * ratio,
    );

    XmlDocument? metadata;
    if (!options.hide && backupJson != null) {
      final envelope = GuapuCodec.encodeEnvelope(
        backupJson,
        options: options.toJson(),
      );
      metadata = GuapuCodec.buildXmpMetadata(envelope);
    }

    final doc = pw.Document(
      title: book.title,
      creator: '家谱',
      metadata: metadata,
    );
    final image = pw.MemoryImage(rawPng);
    doc.addPage(
      pw.Page(
        pageFormat: pageFormat,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Center(
          child: pw.Image(image, fit: pw.BoxFit.contain),
        ),
      ),
    );
    final pdfBytes = await doc.save();
    if (pdfBytes.length > maxGuapuFileBytes) {
      throw const GuapuPayloadTooLargeException();
    }
    return pdfBytes;
  }
}
