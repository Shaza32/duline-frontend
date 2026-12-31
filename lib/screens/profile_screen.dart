import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../state/global_state.dart';
import '../state/auth_state.dart';
import '../localization/app_strings.dart';
import '../localization/strings_ext.dart';
import '../theme/app_colors.dart';
import '../theme/app_gradients.dart';
import '../services/notifications/notification_lifecycle_service.dart';
import 'notification_settings_screen.dart';
import 'personal_info_screen.dart';
import 'duline_tour.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  String _tr(BuildContext context, String en, String de, String ar) {
    switch (Localizations.localeOf(context).languageCode) {
      case 'de':
        return de;
      case 'ar':
        return ar;
      default:
        return en;
    }
  }

  ImageProvider? _avatarProvider(AuthState auth) {
    final url = auth.avatarUrl;
    final path = auth.profileImagePath;

    if (url != null && url.isNotEmpty) {
      return NetworkImage(url);
    }

    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      return FileImage(File(path));
    }

    return null;
  }

  void _openPersonalInfo(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const PersonalInfoScreen()));
  }

  Future<void> _openGuide(BuildContext context) async {
    final url = Uri.parse('https://youtube.com/shorts/PgG2iZaUJYs');
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The device may have no browser available.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(_tr(context, 'Could not open the video. Try the welcome tour.',
          'Video nicht verfügbar. Starte die Tour.',
          'تعذّر فتح الفيديو. جرّب الجولة التعريفية.')),
    ));
  }

  void _openNotificationSettings(BuildContext context) {
    final auth = context.read<AuthState>();
    final userId = auth.userId;
    final generation = auth.sessionGeneration;
    if (userId == null || !auth.isCurrentSession(generation)) return;

    final lifecycle = context.read<NotificationLifecycleService>();

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => NotificationSettingsScreen(
          userId: userId,
          generation: generation,
          onMasterChanged: lifecycle.masterPreferenceChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    final gs = context.watch<GlobalState>();
    final s = context.strings;

    final avatar = _avatarProvider(auth);

    final initials = (auth.name?.trim().isNotEmpty ?? false)
        ? auth.name!.trim().characters.first.toUpperCase()
        : s.unknownUserInitial;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          s.titleProfile,
          style: const TextStyle(
            color: AppColors.gold,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 32),
          children: [
            Center(
              child: Column(
                children: [
                  GestureDetector(
                    onTap: () => _openPersonalInfo(context),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: AppGradients.gold,
                          ),
                          child: CircleAvatar(
                            radius: 49,
                            backgroundColor: AppColors.card,
                            backgroundImage: avatar,
                            child: avatar == null
                                ? Text(
                                    initials,
                                    style: const TextStyle(
                                      color: AppColors.gold,
                                      fontSize: 36,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                        PositionedDirectional(
                          end: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.gold,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.background,
                                width: 3,
                              ),
                            ),
                            child: const Icon(
                              Icons.edit_outlined,
                              color: Colors.black,
                              size: 17,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    auth.name ?? s.noName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 25,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    auth.email ?? s.noEmail,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    onPressed: () => _openPersonalInfo(context),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.gold,
                      side: const BorderSide(color: AppColors.gold),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: Text(
                      _tr(
                        context,
                        'Edit profile',
                        'Profil bearbeiten',
                        'تعديل الملف الشخصي',
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 36),

            _sectionTitle(
              _tr(
                context,
                'ACCOUNT SETTINGS',
                'KONTOEINSTELLUNGEN',
                'إعدادات الحساب',
              ),
            ),

            const SizedBox(height: 10),

            _settingsCard([
              _settingsTile(
                icon: Icons.person_outline,
                title: s.personalInfoTitle,
                subtitle: _tr(
                  context,
                  'Name, photo and password',
                  'Name, Foto und Passwort',
                  'الاسم والصورة وكلمة المرور',
                ),
                onTap: () => _openPersonalInfo(context),
              ),
              const Divider(
                height: 1,
                indent: 16,
                endIndent: 16,
                color: AppColors.border,
              ),
              _settingsTile(
                icon: Icons.language,
                title: s.languageTitle,
                subtitle: _langLabel(gs.currentLang, s),
                onTap: () => _showLanguageDialog(context),
              ),
              const Divider(
                height: 1,
                indent: 16,
                endIndent: 16,
                color: AppColors.border,
              ),
              _settingsTile(
                icon: Icons.notifications_outlined,
                title: s.notificationSettings.title,
                subtitle: s.notificationSettings.summary,
                onTap: () => _openNotificationSettings(context),
              ),
            ]),
            const SizedBox(height: 28),
            _sectionTitle(_tr(context, 'HELP & SUPPORT', 'HILFE & SUPPORT', 'المساعدة والدعم')),
            const SizedBox(height: 10),
            _settingsCard([
              _settingsTile(
                icon: Icons.play_circle_outline,
                title: _tr(context, 'How to use Duline', 'So funktioniert Duline', 'كيفية استخدام Duline'),
                subtitle: _tr(context, '25 sec · English · YouTube',
                    '25 Sek. · Englisch · YouTube', '٢٥ ثانية · بالإنكليزية · YouTube'),
                onTap: () => _openGuide(context),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.border),
              _settingsTile(
                icon: Icons.explore_outlined,
                title: _tr(context, 'Replay welcome tour', 'Tour wiederholen', 'إعادة الجولة التعريفية'),
                subtitle: _tr(context, 'Practice with a sample task',
                    'Mit einer Beispielaufgabe üben', 'تدرّب على مهمة تجريبية'),
                onTap: () => DulineTour.open(context),
              ),
            ]),

            const SizedBox(height: 28),

            _sectionTitle(_tr(context, 'SESSION', 'SITZUNG', 'جلسة الحساب')),

            const SizedBox(height: 10),

            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.3),
                ),
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 5,
                  ),
                  leading: const Icon(Icons.logout, color: AppColors.error),
                  title: Text(
                    s.logout,
                    style: const TextStyle(
                      color: AppColors.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: AppColors.error,
                  ),
                  onTap: () => _confirmLogout(context),
                ),
              ),
            ),

            const SizedBox(height: 42),

            Center(
              child: ShaderMask(
                shaderCallback: (bounds) =>
                    AppGradients.gold.createShader(bounds),
                child: const Text(
                  'D U L I N E',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 3,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 8),

            Text(
              _tr(
                context,
                'Together. Better organized.',
                'Gemeinsam. Besser organisiert.',
                'معاً، بتنظيم أفضل.',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        color: AppColors.lightGold,
        fontSize: 12,
        letterSpacing: 1.4,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _settingsCard(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        gradient: AppGradients.darkSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.2)),
      ),
      child: Column(children: children),
    );
  }

  Widget _settingsTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: AppColors.gold.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: AppColors.gold),
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
      ),
      trailing: const Icon(
        Icons.chevron_right,
        color: AppColors.gold,
        size: 20,
      ),
      onTap: onTap,
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final auth = context.read<AuthState>();
    final generation = auth.sessionGeneration;
    if (!auth.isCurrentSession(generation)) return;
    final s = context.stringsRead;
    final prompt = _tr(
      context,
      'Are you sure you want to log out?',
      'Möchtest du dich wirklich abmelden?',
      'هل تريد تسجيل الخروج؟',
    );
    final expired = _tr(
      context,
      'Session expired. Close this dialog.',
      'Sitzung abgelaufen. Bitte Fenster schließen.',
      'انتهت الجلسة. أغلق هذه النافذة.',
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: auth,
        builder: (_, child) {
          final valid = auth.isCurrentSession(generation);
          return AlertDialog(
            backgroundColor: AppColors.surface,
            title: Text(
              s.logout,
              style: const TextStyle(color: AppColors.gold),
            ),
            content: Text(
              valid ? prompt : expired,
              style: const TextStyle(color: AppColors.textPrimary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(
                  s.cancelBtn,
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
              ),
              TextButton(
                onPressed: valid
                    ? () {
                        if (auth.isCurrentSession(generation) &&
                            ModalRoute.of(ctx)?.isCurrent == true) {
                          Navigator.pop(ctx, true);
                        }
                      }
                    : null,
                child: Text(s.logout),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true ||
        !context.mounted ||
        !auth.isCurrentSession(generation))
      return;

    await auth.logout(clearAvatar: false);
  }

  void _showLanguageDialog(BuildContext context) {
    final gs = context.read<GlobalState>();
    final s = context.stringsRead;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          s.chooseLanguageTitle,
          style: const TextStyle(color: AppColors.gold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _languageTile(ctx, gs, AppLang.en, 'English'),
            _languageTile(ctx, gs, AppLang.de, 'Deutsch'),
            _languageTile(ctx, gs, AppLang.ar, 'العربية'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              s.closeBtn,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _languageTile(
    BuildContext context,
    GlobalState gs,
    AppLang lang,
    String label,
  ) {
    final selected = gs.currentLang == lang;

    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: selected ? AppColors.gold : AppColors.textSecondary,
      ),
      title: Text(
        label,
        style: TextStyle(
          color: selected ? AppColors.gold : AppColors.textPrimary,
        ),
      ),
      onTap: () {
        gs.setLang(lang);
        Navigator.pop(context);
      },
    );
  }

  String _langLabel(AppLang lang, AppStrings s) {
    switch (lang) {
      case AppLang.de:
        return s.langGerman;
      case AppLang.ar:
        return s.langArabic;
      default:
        return s.langEnglish;
    }
  }
}
