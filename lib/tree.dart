import 'dart:math';

import 'package:flutter/material.dart';

import 'book.dart';
import 'layout.dart';
import 'media_ui.dart';
import 'kin.dart';

const pine = Color(0xff185849);
const seal = Color(0xffb14833);
const gold = Color(0xffab702b);

class Tree extends StatefulWidget {
  final Book book;
  final Person focus;
  final ValueChanged<Person> open;
  const Tree(this.book, this.focus, this.open, {super.key});
  @override
  State<Tree> createState() => _TreeState();
}

class _TreeState extends State<Tree> {
  final camera = TransformationController();
  final folded = <String>{};
  bool highlight = false;
  bool mini = false;
  Person? destination;
  bool showCare = true;
  @override
  void didUpdateWidget(Tree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focus != widget.focus || oldWidget.book != widget.book) {
      destination = null;
      target = widget.focus;
      folded.clear();
      recenter = true;
      fit = false;
    }
  }

  late Person target = widget.focus;
  bool recenter = true;
  bool fit = false;
  @override
  void dispose() {
    camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final layout = Pedigree(book, folded);
    final care = book.careLinks();
    final origin = book.offset;
    final pos = layout.points;

    final kin = destination == null ? null : Kin(book);
    final route = kin?.path(target, destination!) ?? <Person>[];
    final active =
        highlight ? layout.lineage(target.id) : route.map((x) => x.id).toSet();
    final me = book.me;
    return LayoutBuilder(
      builder: (context, c) {
        void jump(Person p) {
          setState(() {
            if (!pos.containsKey(p.id)) folded.clear();
            destination = null;
            target = p;
            recenter = true;
          });
        }

        if (recenter || fit) {
          final s = fit
              ? min(
                  1.0,
                  min(
                    c.maxWidth / (layout.size.width - 420),
                    (c.maxHeight - 88) / (layout.size.height - 480),
                  ),
                ).clamp(.005, 1.0)
              : 1.0;
          final o = fit
              ? Offset(layout.size.width / 2, layout.size.height / 2 - 20)
              : pos[target.id]!;
          camera.value = Matrix4.translationValues(
            c.maxWidth / 2 - s * o.dx,
            c.maxHeight / 2 - 20 - s * o.dy,
            0,
          )..scaleByDouble(s, s, 1, 1);
          recenter = false;
          fit = false;
        }
        void toggle(Family f) {
          final anchor = f.members.last;
          final old = pos[anchor]!;
          setState(() {
            destination = null;
            if (!folded.add(f.key)) folded.remove(f.key);
            final next = Pedigree(book, folded);
            if (!next.points.containsKey(target.id))
              target = book.person(anchor);
            final d = old - next.points[anchor]!;
            camera.value = camera.value.clone()
              ..translateByDouble(d.dx, d.dy, 0, 1);
          });
        }

        return Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                constrained: false,
                transformationController: camera,
                minScale: .005,
                maxScale: 3,
                boundaryMargin: const EdgeInsets.all(double.infinity),
                child: SizedBox.fromSize(
                  size: layout.size,
                  child: AnimatedBuilder(
                    animation: camera,
                    builder: (_, child) {
                      final bounds = Rect.fromPoints(
                              camera.toScene(Offset.zero),
                              camera.toScene(Offset(c.maxWidth, c.maxHeight)))
                          .inflate(128);
                      final tiny = camera.value.getMaxScaleOnAxis() < 0.25 &&
                          book.people.length > 100;
                      return Stack(children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: Lines(book, layout, active,
                                care: showCare ? care : const []),
                          ),
                        ),
                        for (final p in book.people)
                          if (pos.containsKey(p.id) &&
                              bounds.contains(pos[p.id]!) &&
                              (!tiny || p == target))
                            Positioned(
                              left: pos[p.id]!.dx - 62,
                              top: pos[p.id]!.dy - 50,
                              width: 124,
                              height: 100,
                              child: MemberTile(
                                p,
                                p.level + origin,
                                p == target,
                                p == me,
                                active.isNotEmpty && !active.contains(p.id),
                                () => widget.open(p),
                                () => jump(p),
                              ),
                            ),
                        for (final f in layout.visible)
                          if (!tiny &&
                              f.children.isNotEmpty &&
                              bounds.contains(pos[f.members.last]!))
                            Positioned(
                              left: pos[f.members.last]!.dx + 17,
                              top: pos[f.members.last]!.dy + 44,
                              child: IconButton.filledTonal(
                                tooltip:
                                    folded.contains(f.key) ? '展开后代' : '折叠后代',
                                onPressed: () => toggle(f),
                                icon: Icon(
                                  folded.contains(f.key)
                                      ? Icons.add
                                      : Icons.remove,
                                  size: 18,
                                ),
                              ),
                            ),
                      ]);
                    },
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 12,
              child: Chip(
                label: AnimatedBuilder(
                    animation: camera,
                    builder: (_, __) => Text(
                        '${pos.length}人 · ${(camera.value.getMaxScaleOnAxis() * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontSize: 12))),
              ),
            ),
            Positioned(
              top: 8,
              right: 12,
              child: FilterChip(
                selected: highlight,
                label: const Text('直系高亮'),
                onSelected: (v) => setState(() {
                  destination = null;
                  highlight = v;
                }),
              ),
            ),
            if (care.isNotEmpty)
              Positioned(
                top: 62,
                left: 12,
                child: FilterChip(
                  label: const Text('非生亲连线'),
                  avatar: const Icon(Icons.family_restroom,
                      color: careInk, size: 20),
                  selected: showCare,
                  onSelected: (v) => setState(() => showCare = v),
                ),
              ),
            Positioned(
                right: 12,
                top: 62,
                child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                          tooltip: '查找与路径',
                          icon: const Icon(Icons.search),
                          onPressed: () async {
                            var q = '';
                            final choice = await showModalBottomSheet<
                                    (Person, bool)>(
                                context: context,
                                isScrollControlled: true,
                                useSafeArea: true,
                                builder: (m) =>
                                    StatefulBuilder(builder: (m, refresh) {
                                      final results = book.people
                                          .where((p) =>
                                              p.name.contains(q) ||
                                              (p.info['alias'] ?? '')
                                                  .contains(q))
                                          .toList();
                                      return Padding(
                                          padding: EdgeInsets.only(
                                              bottom: MediaQuery.viewInsetsOf(m)
                                                  .bottom),
                                          child: FractionallySizedBox(
                                              heightFactor: .8,
                                              child: Column(children: [
                                                Padding(
                                                    padding:
                                                        const EdgeInsets.all(
                                                            16),
                                                    child: TextField(
                                                        autofocus: true,
                                                        decoration: InputDecoration(
                                                            labelText:
                                                                '搜索姓名 · 从${target.name}查看路径'),
                                                        onChanged: (s) =>
                                                            refresh(() =>
                                                                q = s.trim()))),
                                                Expanded(
                                                    child: ListView.builder(
                                                        itemCount:
                                                            results.length,
                                                        itemBuilder: (_, i) {
                                                          final p = results[i];
                                                          return ListTile(
                                                              title:
                                                                  Text(p.name),
                                                              subtitle: Text(
                                                                  '第 ${p.level + origin} 世  ${p.info["branch"] ?? ""}  ${p.info["birth"] ?? ""}'),
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      m, (
                                                                    p,
                                                                    false
                                                                  )),
                                                              trailing: TextButton(
                                                                  onPressed: () =>
                                                                      Navigator
                                                                          .pop(
                                                                              m,
                                                                              (
                                                                            p,
                                                                            true
                                                                          )),
                                                                  child: const Text(
                                                                      '看路径')));
                                                        }))
                                              ])));
                                    }));
                            if (choice == null || !context.mounted) return;
                            if (!choice.$2) {
                              jump(choice.$1);
                              return;
                            }
                            if (Kin(book).path(target, choice.$1).isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('未找到关联')));
                              return;
                            }
                            setState(() {
                              folded.clear();
                              destination = choice.$1;
                              highlight = false;
                              showCare = true;
                              fit = true;
                            });
                          }),
                      IconButton(
                          tooltip: '小地图',
                          icon: Icon(mini ? Icons.map : Icons.map_outlined),
                          onPressed: () => setState(() => mini = !mini))
                    ]))),
            if (mini)
              Positioned(
                  right: 12,
                  bottom: destination == null ? 78 : 138,
                  child: GestureDetector(
                      onTapDown: (d) {
                        final point = Offset(
                            d.localPosition.dx * layout.size.width / 140,
                            d.localPosition.dy * layout.size.height / 90);
                        final scale = camera.value.getMaxScaleOnAxis();
                        camera.value = Matrix4.translationValues(
                            c.maxWidth / 2 - point.dx * scale,
                            c.maxHeight / 2 - point.dy * scale,
                            0)
                          ..scaleByDouble(scale, scale, 1, 1);
                      },
                      child: CustomPaint(
                          size: const Size(140, 90),
                          painter: MiniMap(layout, camera, c.biggest)))),
            if (destination != null)
              Positioned(
                  left: 12,
                  right: 12,
                  bottom: 78,
                  child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      child: Row(children: [
                        Expanded(
                            child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Text(
                                    '  ${kin!.label(route)}  ·  ${route.map((p) => p.name).join(" → ")}',
                                    style: const TextStyle(color: pine)))),
                        IconButton(
                            tooltip: '退出路径',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                                  destination = null;
                                  recenter = true;
                                }))
                      ]))),
            Positioned(
              bottom: 10,
              left: 12,
              right: 12,
              child: Material(
                color: Colors.white,
                elevation: 2,
                shadowColor: Colors.black26,
                borderRadius: BorderRadius.circular(24),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      tooltip: '全图',
                      onPressed: () => setState(() {
                        fit = true;
                      }),
                      icon: const Icon(Icons.fit_screen_outlined),
                    ),
                    IconButton(
                      tooltip: '全部展开',
                      onPressed: folded.isEmpty
                          ? null
                          : () => setState(() {
                                folded.clear();
                                recenter = true;
                              }),
                      icon: const Icon(Icons.unfold_more),
                    ),
                    IconButton(
                      tooltip: '回到选中人物',
                      onPressed: () => jump(target),
                      icon: const Icon(Icons.my_location),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        if (me != null) {
                          jump(me);
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('点击自己的人物卡片，选择「设为本人」')),
                          );
                        }
                      },
                      icon: const Icon(Icons.person_pin_outlined),
                      label: const Text('本人'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class MiniMap extends CustomPainter {
  final Pedigree layout;
  final TransformationController camera;
  final Size viewport;
  MiniMap(this.layout, this.camera, this.viewport) : super(repaint: camera);
  @override
  void paint(Canvas c, Size s) {
    final frame = Offset.zero & s;
    c.drawRect(frame, Paint()..color = Colors.white);
    final x = s.width / layout.size.width, y = s.height / layout.size.height;
    Offset project(Offset p) => Offset(p.dx * x, p.dy * y);
    final dot = Paint()..color = pine;
    for (final p in layout.points.values) {
      c.drawCircle(project(p), 1.6, dot);
    }
    final rect = Rect.fromPoints(project(camera.toScene(Offset.zero)),
        project(camera.toScene(viewport.bottomRight(Offset.zero))));
    c.save();
    c.clipRect(frame);
    c.drawRect(
        rect.inflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = seal
          ..strokeWidth = 2);
    c.restore();
  }

  @override
  bool shouldRepaint(MiniMap old) => true;
}

class MemberTile extends StatelessWidget {
  final Person p;
  final int generation;
  final bool selected, self, dim;
  final VoidCallback open, focus;
  const MemberTile(
    this.p,
    this.generation,
    this.selected,
    this.self,
    this.dim,
    this.open,
    this.focus, {
    super.key,
  });
  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : pine;
    final avatarImage =
        mediaImageProvider(p.info['avatar'], media: MediaScope.maybeOf(context));
    final birth = yearOf(p.info['birth']);
    final end = p.info['state'] == '在世' ? '至今' : yearOf(p.info['death']);
    return Opacity(
      opacity: dim ? 0.42 : 1,
      child: Material(
        color: selected ? pine : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(
            color: self ? gold : const Color(0xffd5e0d9),
            width: self ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: open,
          onLongPress: focus,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '第 $generation 世${self ? " · 本人" : ""}',
                    style: TextStyle(
                      fontSize: 12,
                      color: selected ? Colors.white70 : seal,
                    ),
                  ),
                  if (avatarImage != null)
                    CircleAvatar(
                      radius: 14,
                      backgroundImage: avatarImage,
                      onBackgroundImageError: (_, __) {},
                    ),
                  SizedBox(
                    width: 108,
                    child: Text(
                      p.name,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ),
                  if (birth != '？' || end != '？')
                    Text(
                      '$birth — $end',
                      style: TextStyle(fontSize: 12, color: color),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String yearOf(String? value) =>
    RegExp(r'^\d{1,4}').firstMatch(value ?? '')?.group(0) ?? '？';

const careInk = Color(0xff554599);

class Lines extends CustomPainter {
  final Book book;
  final Pedigree layout;
  final Set<String> active;
  final List<CareLink> care;
  Lines(this.book, this.layout, this.active, {this.care = const []});
  @override
  void paint(Canvas canvas, Size size) {
    final pos = layout.points;
    if (book.people.length > 100) {
      final dots = Paint()..color = pine;
      for (final center in pos.values) {
        canvas.drawCircle(center, 12, dots);
      }
    }
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final (a, b, type) in book.links) {
      final u = pos[a], v = pos[b];
      if (u == null || v == null || type != 0) continue;
      pen
        ..color = seal
        ..strokeWidth = 1.8;
      final path = Path()..moveTo(u.dx, u.dy);
      if ((v.dx - u.dx).abs() > 150) {
        path
          ..lineTo(u.dx, u.dy - 62)
          ..lineTo(v.dx, v.dy - 62);
      }
      path.lineTo(v.dx, v.dy);
      for (final m in path.computeMetrics()) {
        for (double i = 0; i < m.length; i += 8) {
          canvas.drawPath(m.extractPath(i, i + 4), pen);
        }
      }
    }
    for (final strong in [false, true]) {
      for (final entry in layout.parents.entries) {
        final child = pos[entry.key];
        if (child == null) continue;
        final visible = entry.value.where(pos.containsKey).toList();
        if (visible.isEmpty) continue;
        final mid = visible.fold<double>(0, (s, id) => s + pos[id]!.dx) /
            visible.length;
        for (final id in visible) {
          final lit = active.contains(id) && active.contains(entry.key);
          if (lit != strong) continue;
          final p = pos[id]!;
          pen
            ..color = lit
                ? seal
                : active.isEmpty
                    ? const Color(0xff639081)
                    : const Color(0xffc7d1cc)
            ..strokeWidth = lit ? 3 : 1.6;
          canvas.drawPath(
            Path()
              ..moveTo(p.dx, p.dy + 50)
              ..lineTo(p.dx, p.dy + 67)
              ..lineTo(mid, p.dy + 67)
              ..lineTo(mid, p.dy + 92)
              ..lineTo(child.dx, p.dy + 92)
              ..lineTo(child.dx, child.dy - 50),
            pen,
          );
        }
      }
    }
    for (final e in care) {
      final a = pos[e.parent.id], b = pos[e.child.id];
      if (a == null || b == null) continue;
      final lane = careTypes.indexOf(e.kind);
      final x = (lane - 1) * 19.0 - 26;
      final start = a + Offset(x, 50);
      final end = b + Offset(x, -50);
      final y = a.dy + 79 + lane * 16;
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..lineTo(start.dx, y)
        ..lineTo(end.dx, y)
        ..lineTo(end.dx, end.dy);
      final color = active.isEmpty ? careInk : const Color(0xffafa7cb);
      pen
        ..color = color
        ..strokeWidth = 2.2;
      for (final m in path.computeMetrics()) {
        for (double i = 0; i < m.length; i += 12) {
          canvas.drawPath(m.extractPath(i, i + 6), pen);
        }
      }
      final fill = Paint()..color = color;
      canvas.drawCircle(start, 3, fill);
      canvas.drawPath(
          Path()
            ..moveTo(end.dx - 4, end.dy - 6)
            ..lineTo(end.dx, end.dy)
            ..lineTo(end.dx + 4, end.dy - 6)
            ..close(),
          fill);
      final center = end - Offset(0, 16 + lane * 15.0);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(center: center, width: 33, height: 16),
              const Radius.circular(5)),
          fill);
      final label = TextPainter(
          text: TextSpan(
              text: e.kind,
              style: const TextStyle(
                  color: Colors.white, fontSize: 12, height: 1)),
          textDirection: TextDirection.ltr)
        ..layout();
      label.paint(canvas, center - Offset(label.width / 2, label.height / 2));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(Lines old) => true;
}
