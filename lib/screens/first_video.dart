import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

bool freshInstall(DateTime? installed, DateTime? updated) =>
    installed != null && updated != null && installed.isAtSameMomentAs(updated);

@visibleForTesting
DateTime? testInstallation;

Future<bool> claimIntro(bool Function() active) async {
  try {
    final fake = kDebugMode ? testInstallation : null;
    final info = fake == null ? await PackageInfo.fromPlatform() : null;
    final installed = fake ?? info?.installTime;
    final prefs = await SharedPreferences.getInstance();
    const preview = kDebugMode && bool.fromEnvironment('DULINE_UPDATE_PREVIEW');
    final demo = preview && info?.packageName == 'at.nestly.app.e2e';
    if (!demo && !freshInstall(installed, fake ?? info?.updateTime)) return false;
    final key = demo ? 'duline.demo.intro' :
        'duline.intro.${installed!.millisecondsSinceEpoch}';
    if (!active() || prefs.getBool(key) == true) return false;
    return await prefs.setBool(key, true);
  } catch (_) {
    return false;
  }
}

class FirstVideo extends StatefulWidget {
  const FirstVideo({super.key});
  @override
  State<FirstVideo> createState() => _FirstVideoState();
}

class _FirstVideoState extends State<FirstVideo> {
  VideoPlayerController? player;
  bool failed = false;
  bool leaving = false;

  @override
  void initState() {
    super.initState();
    if (!kDebugMode || testInstallation == null) start();
  }

  Future<void> start() async {
    try {
      final p = VideoPlayerController.asset('assets/duline_intro.mp4');
      player = p;
      await p.initialize().timeout(const Duration(seconds: 8));
      if (!mounted || leaving) return;
      await p.setVolume(0);
      if (!mounted || leaving) return;
      setState(() {});
      await p.play();
    } catch (_) {
      if (mounted && !leaving) setState(() => failed = true);
    }
  }

  void close(bool tour) {
    if (leaving || ModalRoute.of(context)?.isCurrent != true) return;
    leaving = true;
    Navigator.pop(context, tour);
  }

  @override
  void dispose() {
    player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xFFFFCF65);
    final p = player;
    return Scaffold(
      backgroundColor: const Color(0xff0b0b0e),
      body: SafeArea(child: Column(children: [
        Align(alignment: Alignment.centerRight, child: TextButton(
          onPressed: () => close(false),
          child: const Text('Skip', style: TextStyle(color: gold)))),
        Expanded(child: failed || p == null
            ? const Center(child: Text('Welcome to Duline', style: TextStyle(color: gold)))
            : ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: p,
                builder: (_, v, child) {
                  if (v.hasError) return const Center(child: Text('Welcome to Duline',
                      style: TextStyle(color: gold)));
                  if (!v.isInitialized) return const SizedBox.shrink();
                  return Column(children: [
                    Expanded(child: Center(child: AspectRatio(
                        aspectRatio: v.aspectRatio, child: VideoPlayer(p)))),
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      IconButton(color: gold, tooltip: v.isPlaying ? 'Pause' : 'Play',
                        onPressed: () async {
                          if (v.isPlaying) { await p.pause(); return; }
                          if (v.isCompleted) await p.seekTo(Duration.zero);
                          if (mounted && !leaving) await p.play();
                        }, icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow)),
                      IconButton(color: gold, tooltip: v.volume == 0 ? 'Unmute' : 'Mute',
                        onPressed: () => p.setVolume(v.volume == 0 ? 1 : 0),
                        icon: Icon(v.volume == 0 ? Icons.volume_off : Icons.volume_up)),
                    ]),
                  ]);
                })),
        Wrap(alignment: WrapAlignment.center, children: [
          TextButton(onPressed: () => close(true),
              child: const Text('Take a tour', style: TextStyle(color: gold))),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: gold,
              foregroundColor: Colors.black), onPressed: () => close(false),
              child: const Text("Let's get started")),
        ]),
        const SizedBox(height: 8),
      ])),
    );
  }
}
