import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tour_copy.dart';

enum TourExit { skip, finish, group }

class DulineTour extends StatefulWidget {
  const DulineTour({super.key, this.offerGroup = false});

  final bool offerGroup;
  static String _key(String uid) => 'duline.tour.v1.$uid';

  static Future<bool> shouldShow(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_key(uid)) != true;
    } catch (_) {
      // A broken local store must never block normal navigation.
      return false;
    }
  }

  static Future<void> remember(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key(uid), true);
    } catch (_) {
      // If storage is unavailable, the next session can offer the tour again.
    }
  }

  static Future<TourExit?> open(BuildContext context, {bool offerGroup = false}) {
    return Navigator.of(context).push<TourExit>(
      MaterialPageRoute<TourExit>(
        fullscreenDialog: true,
        builder: (_) => DulineTour(offerGroup: offerGroup),
      ),
    );
  }

  @override
  State<DulineTour> createState() => _DulineTourState();
}

class _DulineTourState extends State<DulineTour> {
  int index = 0;
  bool reminders = true;
  static const gold = Color(0xFFFFCF65);
  static const muted = Color(0xFFCDC9C1);
  static const icons = [
    Icons.home_outlined, Icons.groups_outlined, Icons.add_task,
    Icons.person_add_alt_1, Icons.task_alt, Icons.checklist,
    Icons.notifications_outlined,
  ];

  void leave(TourExit result) {
    if (ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = tourCopy[Localizations.localeOf(context).languageCode] ??
        tourCopy['en']!;
    final step = copy.steps[index];
    final last = index == copy.steps.length - 1;
    final group = last && widget.offerGroup;
    return PopScope<TourExit>(
      canPop: index == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && index > 0) setState(() => index--);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B0D),
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0.55, -0.3),
              radius: 0.9,
              colors: [Color(0xFF251E10), Color(0xFF0B0B0D)],
            ),
          ),
          child: SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(children: [
                  if (index > 0)
                    Flexible(child: TextButton(
                      onPressed: () => setState(() => index--),
                      child: Text(copy.back, style: const TextStyle(color: gold)),
                    )),
                  const Spacer(),
                  Flexible(child: TextButton(
                    onPressed: () => leave(TourExit.skip),
                    child: Text(copy.skip, style: const TextStyle(color: muted)),
                  )),
                ]),
              ),
              Expanded(child: Center(child: SingleChildScrollView(
                key: ValueKey(index),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 450),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (index == 0)
                      Image.asset('assets/duline_logo_new.png',
                          height: 190, excludeFromSemantics: true)
                    else
                      Icon(icons[index], color: gold, size: 62),
                    const SizedBox(height: 16),
                    const Text('DULINE', textDirection: TextDirection.ltr,
                        style: TextStyle(color: gold, letterSpacing: 5,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 16),
                    Semantics(header: true, liveRegion: true, child: Text(
                      step.title, textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 30,
                          fontWeight: FontWeight.bold),
                    )),
                    const SizedBox(height: 12),
                    Text(step.body, textAlign: TextAlign.center,
                        style: const TextStyle(color: muted, fontSize: 17, height: 1.45)),
                    if (index > 0) ...[
                      const SizedBox(height: 24),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: const Color(0xFF19191B),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: gold),
                        ),
                        child: index == 6
                            ? Row(children: [
                                Expanded(child: Text(copy.reminder,
                                    style: const TextStyle(color: Colors.white))),
                                Semantics(label: copy.reminder, child: Switch(
                                  value: reminders,
                                  activeTrackColor: gold,
                                  activeThumbColor: Colors.black,
                                  onChanged: (v) => setState(() => reminders = v),
                                )),
                              ])
                            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(copy.group, style: const TextStyle(color: gold, fontSize: 17)),
                                if (index >= 2) ...[
                                  const SizedBox(height: 8),
                                  Text(copy.task, style: TextStyle(
                                    color: Colors.white, fontSize: 21,
                                    decoration: index == 5 ? TextDecoration.lineThrough : null,
                                    decorationColor: gold,
                                  )),
                                  Text(index >= 4 ? '${copy.time} · ${copy.me}' : copy.time,
                                      style: const TextStyle(color: muted)),
                                ],
                                if (index == 5) ...[
                                  const SizedBox(height: 12),
                                  const LinearProgressIndicator(value: 1, color: gold),
                                  Text('✓ ${copy.done}  100%', style: const TextStyle(color: gold)),
                                ],
                              ]),
                      ),
                      const SizedBox(height: 12),
                      Text(copy.demo, textAlign: TextAlign.center,
                          style: const TextStyle(color: muted)),
                    ],
                    const SizedBox(height: 32),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(double.infinity, 56),
                        backgroundColor: gold, foregroundColor: Colors.black,
                        textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                      ),
                      onPressed: () {
                        if (last) {
                          leave(group ? TourExit.group : TourExit.finish);
                        } else {
                          setState(() => index++);
                        }
                      },
                      child: Text(group ? copy.join : step.action,
                          textAlign: TextAlign.center),
                    ),
                    if (group)
                      TextButton(onPressed: () => leave(TourExit.finish),
                        child: Text(copy.finish, style: const TextStyle(color: gold))),
                  ]),
                ),
              ))),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text('${index + 1} / ${copy.steps.length}',
                    textDirection: TextDirection.ltr, style: const TextStyle(color: gold)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
