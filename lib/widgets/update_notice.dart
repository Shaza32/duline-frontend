import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

bool shouldNotifyUpdate(int version, int? lastVersion, int? lastTime, int now) =>
    version > 0 && (lastVersion != version || lastTime == null ||
        now < lastTime || now - lastTime >= const Duration(days: 1).inMilliseconds);

Future<void> checkDulineUpdate(BuildContext context, bool Function() active) async {
  if (!Platform.isAndroid || !active()) return;
  const demo = kDebugMode && bool.fromEnvironment('DULINE_UPDATE_PREVIEW');
  if (!demo && !kReleaseMode) return;
  try {
    int version;
    if (demo) {
      version = 1;
    } else {
      final info = await InAppUpdate.checkForUpdate().timeout(const Duration(seconds: 6));
      if (info.packageName != 'at.nestly.app' ||
          info.updateAvailability != UpdateAvailability.updateAvailable) return;
      version = info.availableVersionCode ?? 0;
    }
    final prefs = await SharedPreferences.getInstance();
    const key = 'duline.play.notice';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!demo && !shouldNotifyUpdate(version, prefs.getInt(key),
        prefs.getInt('$key.time'), now)) return;
    if (!context.mounted || !active() ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) return;
    final lang = Localizations.localeOf(context).languageCode;
    String tr(String en, String de, String ar) =>
        lang == 'ar' ? ar : lang == 'de' ? de : en;
    final update = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18181B),
        icon: const Icon(Icons.system_update, color: Color(0xFFFFCF65)),
        title: Text(tr('Update available', 'Update verfügbar', 'تحديث متاح'),
            style: const TextStyle(color: Colors.white)),
        content: Text(tr('A new version of Duline is available on Google Play.',
            'Eine neue Version von Duline ist bei Google Play verfügbar.',
            'يتوفر إصدار جديد من Duline على Google Play.'),
            style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Later', 'Später', 'لاحقاً'),
                  style: const TextStyle(color: Colors.white))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFFCF65),
                foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Update', 'Aktualisieren', 'تحديث')),
          ),
        ],
      ),
    );
    if (update == true && context.mounted && active()) {
      bool opened = false;
      try {
        opened = await launchUrl(Uri.https('play.google.com', '/store/apps/details',
            {'id': 'at.nestly.app'}), mode: LaunchMode.externalApplication);
      } catch (_) {
        // Keep the update available on the next launch.
      }
      if (!opened) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
              tr('Could not open Google Play.', 'Google Play konnte nicht geöffnet werden.',
                  'تعذّر فتح Google Play.'))));
        }
        return;
      }
    }
    if (!demo) {
      await prefs.setInt('$key.time', now);
      await prefs.setInt(key, version);
    }
  } catch (_) {
    // Play services and local storage are optional for normal startup.
  }
}
