import '../localization/password_strings.dart';
import '../services/password_rules.dart';
import '../widgets/password_strength_meter.dart';
import 'dart:io';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../services/api_client.dart';
import '../services/firebase_auth_service.dart';
import '../state/auth_state.dart';
import '../localization/strings_ext.dart';
import '../theme/app_colors.dart';
import '../theme/app_gradients.dart';
import '../widgets/gold_button.dart';

class PersonalInfoScreen extends StatefulWidget {
  const PersonalInfoScreen({super.key});

  @override
  State<PersonalInfoScreen> createState() => _PersonalInfoScreenState();
}

class _PersonalInfoScreenState extends State<PersonalInfoScreen> {
  late final int _screenGeneration;

  final _nameCtrl = TextEditingController();
  final _oldPassCtrl = TextEditingController();
  final _newPassCtrl = TextEditingController();
  final _confirmPassCtrl = TextEditingController();

  bool _savingName = false;
  bool _savingPass = false;
  bool _uploadingPhoto = false;
  bool _deletingAccount = false;

  bool _hideOld = true;
  bool _hideNew = true;
  bool _hideConfirm = true;

  bool get _busy =>
      _savingName || _savingPass || _uploadingPhoto || _deletingAccount;

  String _tr(String en, String de, String ar) {
    switch (Localizations.localeOf(context).languageCode) {
      case 'de':
        return de;
      case 'ar':
        return ar;
      default:
        return en;
    }
  }

  @override
  void initState() {
    super.initState();
    _screenGeneration = context.read<AuthState>().sessionGeneration;
    _nameCtrl.text = context.read<AuthState>().name ?? '';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _oldPassCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  void _toast(
    String message, {
    bool isError = false,
    ScaffoldMessengerState? messenger,
  }) {
    if (messenger == null && !mounted) return;
    final target = messenger ?? ScaffoldMessenger.of(context);
    if (!target.mounted) return;

    target.showSnackBar(
      SnackBar(
        backgroundColor: AppColors.card,
        behavior: SnackBarBehavior.floating,
        content: Text(
          message,
          style: TextStyle(
            color: isError ? AppColors.error : AppColors.success,
          ),
        ),
      ),
    );
  }

  String _operationError() {
    return _tr(
      'Operation failed. Please try again.',
      'Vorgang fehlgeschlagen. Bitte erneut versuchen.',
      'تعذرت العملية. يرجى المحاولة مجدداً.',
    );
  }

  // Save the profile name.
  Future<void> _saveName() async {
    if (_busy || !context.read<AuthState>().isCurrentSession(_screenGeneration))
      return;

    final s = context.stringsRead;
    final auth = context.read<AuthState>();
    final api = context.read<ApiClient>();
    final uid = auth.userId;

    final name = _nameCtrl.text.trim();

    if (uid == null) {
      _toast(s.sessionExpiredPleaseRelogin, isError: true);
      return;
    }

    if (name.isEmpty) {
      _toast(s.nameRequiredSaveFirst, isError: true);
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() => _savingName = true);

    try {
      final res = await api.put('/api/auth/me', body: {'name': name});

      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }

      if (!mounted ||
          !auth.isCurrentSession(_screenGeneration) ||
          auth.userId != uid)
        return;

      await auth.setNameLocal(name);
      if (!mounted || !auth.isCurrentSession(_screenGeneration)) return;

      _toast(s.nameUpdated);
    } catch (_) {
      if (mounted && auth.isCurrentSession(_screenGeneration)) {
        _toast(_operationError(), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _savingName = false);
      }
    }
  }

  // Change the password after confirmation.
  Future<void> _changePassword() async {
    if (_busy || !context.read<AuthState>().isCurrentSession(_screenGeneration))
      return;

    final s = context.stringsRead;
    final auth = context.read<AuthState>();
    final api = context.read<ApiClient>();

    final oldPassword = _oldPassCtrl.text;
    final newPassword = _newPassCtrl.text;
    final confirmation = _confirmPassCtrl.text;

    if (oldPassword.isEmpty || newPassword.isEmpty || confirmation.isEmpty) {
      _toast(
        _tr(
          'Please fill in all password fields.',
          'Bitte alle Passwortfelder ausfüllen.',
          'يرجى تعبئة جميع حقول كلمة المرور.',
        ),
        isError: true,
      );
      return;
    }

    final issue = checkPassword(newPassword, email: auth.email);
    if (issue != null) {
      _toast(PasswordStrings.of(context).issue(issue), isError: true);
      return;
    }

    if (newPassword != confirmation) {
      _toast(
        _tr(
          'Passwords do not match.',
          'Die Passwörter stimmen nicht überein.',
          'كلمتا المرور غير متطابقتين.',
        ),
        isError: true,
      );
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() => _savingPass = true);

    try {
      final res = await api.put(
        '/api/auth/change-password',
        body: {'oldPassword': oldPassword, 'newPassword': newPassword},
      );

      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }

      if (!mounted || !auth.isCurrentSession(_screenGeneration)) return;

      _oldPassCtrl.clear();
      _newPassCtrl.clear();
      _confirmPassCtrl.clear();

      setState(() {
        _hideOld = true;
        _hideNew = true;
        _hideConfirm = true;
      });

      _toast(s.passwordChanged);
    } catch (_) {
      if (mounted && auth.isCurrentSession(_screenGeneration)) {
        _toast(
          _tr(
            'Password update failed. Check your current password.',
            'Passwortänderung fehlgeschlagen. Prüfe dein aktuelles Passwort.',
            'تعذر تحديث كلمة المرور. تحققي من كلمة المرور الحالية.',
          ),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _savingPass = false);
      }
    }
  }

  // Upload the avatar to the existing Firebase Storage path.
  Future<String> _uploadToFirebaseStorage({
    required String userId,
    required File file,
    required bool Function() sameSession,
  }) async {
    final ext = p.extension(file.path).toLowerCase();

    if (ext != '.png' && ext != '.jpg' && ext != '.jpeg') {
      throw Exception('Unsupported image format');
    }

    final safeExt = ext == '.png' ? '.png' : '.jpg';

    final ref = FirebaseStorage.instance
        .ref()
        .child('avatars')
        .child(userId)
        .child('avatar$safeExt');

    if (!sameSession()) throw StateError('Authentication session changed');
    await ref.putFile(
      file,
      SettableMetadata(
        contentType: safeExt == '.png' ? 'image/png' : 'image/jpeg',
        cacheControl: 'no-cache',
      ),
    );

    if (!sameSession()) throw StateError('Authentication session changed');
    return ref.getDownloadURL();
  }

  Future<void> _showPhotoOptions() async {
    if (_busy || !context.read<AuthState>().isCurrentSession(_screenGeneration))
      return;
    final auth = context.read<AuthState>();
    final uid = auth.userId;
    final refreshToken = auth.refreshToken;
    final hasPhoto = _avatarProvider(auth) != null;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      isDismissible: true,
      enableDrag: true,
      showDragHandle: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.account_circle_outlined,
                color: AppColors.gold,
                size: 44,
              ),
              const SizedBox(height: 12),
              Text(
                context.stringsRead.changePhoto,
                style: const TextStyle(
                  color: AppColors.gold,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 20),
              _photoOption(
                ctx,
                Icons.camera_alt_outlined,
                _tr('Take a photo', 'Foto aufnehmen', 'التقاط صورة'),
                'camera',
              ),
              _photoOption(
                ctx,
                Icons.photo_library_outlined,
                _tr(
                  'Choose from gallery',
                  'Aus Galerie auswählen',
                  'اختيار من المعرض',
                ),
                'gallery',
              ),
              if (hasPhoto)
                _photoOption(
                  ctx,
                  Icons.delete_outline,
                  _tr('Remove photo', 'Foto entfernen', 'حذف الصورة'),
                  'remove',
                  danger: true,
                ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.gold,
                    side: const BorderSide(color: AppColors.gold),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(context.stringsRead.cancelBtn),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted ||
        auth.userId != uid ||
        auth.refreshToken != refreshToken ||
        !auth.isCurrentSession(_screenGeneration) ||
        action == null)
      return;
    if (action == 'remove') {
      await _confirmRemovePhoto();
    } else {
      await _pickAndUploadPhoto(
        action == 'camera' ? ImageSource.camera : ImageSource.gallery,
      );
    }
  }

  Widget _photoOption(
    BuildContext ctx,
    IconData icon,
    String label,
    String action, {
    bool danger = false,
  }) {
    final color = danger ? AppColors.error : AppColors.gold;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          leading: Icon(icon, color: color),
          title: Text(
            label,
            style: TextStyle(
              color: danger ? AppColors.error : AppColors.textPrimary,
            ),
          ),
          trailing: Icon(Icons.chevron_right, color: color),
          onTap: () => Navigator.pop(ctx, action),
        ),
      ),
    );
  }

  Future<void> _pickAndUploadPhoto(ImageSource source) async {
    if (_busy || !context.read<AuthState>().isCurrentSession(_screenGeneration))
      return;
    final s = context.stringsRead;
    final auth = context.read<AuthState>();
    final api = context.read<ApiClient>();
    final firebaseAuth = context.read<FirebaseAuthService>();
    final uid = auth.userId;
    final refreshToken = auth.refreshToken;
    bool sameSession() =>
        auth.isCurrentSession(_screenGeneration) &&
        auth.userId == uid &&
        auth.refreshToken == refreshToken;
    if (uid == null || uid.isEmpty) {
      _toast(s.sessionExpiredPleaseRelogin, isError: true);
      return;
    }
    setState(() => _uploadingPhoto = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (picked == null || !mounted || !sameSession()) return;
      await firebaseAuth.ensureAuthenticated();
      if (!mounted || !sameSession()) return;
      final url = await _uploadToFirebaseStorage(
        userId: uid,
        file: File(picked.path),
        sameSession: sameSession,
      );
      if (!sameSession()) return;
      final uri = Uri.parse(url);
      final displayUrl = uri
          .replace(
            queryParameters: {
              ...uri.queryParameters,
              't': DateTime.now().millisecondsSinceEpoch.toString(),
            },
          )
          .toString();
      final res = await api.put(
        '/api/auth/me',
        body: {'avatarUrl': displayUrl},
      );
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      if (!sameSession()) return;
      await auth.setAvatarUrl(displayUrl);
      if (!mounted || !sameSession()) return;
      _toast(s.photoUpdated);
    } catch (_) {
      if (mounted && auth.isCurrentSession(_screenGeneration))
        _toast(_operationError(), isError: true);
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Future<void> _confirmRemovePhoto() async {
    if (_busy || !context.read<AuthState>().isCurrentSession(_screenGeneration))
      return;
    final auth = context.read<AuthState>();
    final api = context.read<ApiClient>();
    final firebaseAuth = context.read<FirebaseAuthService>();
    final uid = auth.userId;
    final refreshToken = auth.refreshToken;
    bool sameSession() =>
        auth.isCurrentSession(_screenGeneration) &&
        auth.userId == uid &&
        auth.refreshToken == refreshToken;
    if (uid == null || uid.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          _tr('Remove photo?', 'Foto entfernen?', 'حذف الصورة؟'),
          style: const TextStyle(color: AppColors.error),
        ),
        content: Text(
          _tr(
            'Your profile will no longer display this photo.',
            'Dein Profil zeigt dieses Foto nicht mehr an.',
            'لن تظهر هذه الصورة في ملفك الشخصي بعد الآن.',
          ),
          style: const TextStyle(color: AppColors.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              context.stringsRead.cancelBtn,
              style: const TextStyle(color: AppColors.gold),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              context.stringsRead.deleteBtn,
              style: const TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || !sameSession() || _busy) return;
    setState(() => _uploadingPhoto = true);
    try {
      await firebaseAuth.ensureAuthenticated();
      if (!mounted || !sameSession()) return;
      final res = await api.put('/api/auth/me', body: {'avatarUrl': ''});
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      if (!sameSession()) return;
      await auth.clearAvatarUrl();
      if (!sameSession()) return;
      final cleaned = await _deleteAvatarFromStorage(uid, sameSession);
      if (!mounted || !sameSession()) return;
      _toast(
        cleaned
            ? _tr('Photo removed.', 'Foto entfernt.', 'تم حذف الصورة.')
            : _tr(
                'Photo removed from profile, but storage cleanup failed.',
                'Profilfoto entfernt, aber Speicherbereinigung fehlgeschlagen.',
                'تمت إزالة الصورة من الملف الشخصي، لكن تعذر حذف الملف من التخزين.',
              ),
        isError: !cleaned,
      );
    } catch (_) {
      if (mounted && auth.isCurrentSession(_screenGeneration))
        _toast(_operationError(), isError: true);
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  // Best-effort cleanup of existing avatar files.
  Future<bool> _deleteAvatarFromStorage(
    String userId,
    bool Function() sameSession,
  ) async {
    var success = true;
    for (final name in ['avatar.jpg', 'avatar.png']) {
      if (!sameSession()) return false;
      try {
        await FirebaseStorage.instance
            .ref()
            .child('avatars')
            .child(userId)
            .child(name)
            .delete();
      } on FirebaseException catch (e) {
        if (e.code != 'object-not-found') success = false;
      } catch (_) {
        success = false;
      }
    }
    return success;
  }

  Future<void> _confirmDeleteAccount() async {
    if (_busy || !context.read<AuthState>().isCurrentSession(_screenGeneration))
      return;

    final s = context.stringsRead;
    final auth = context.read<AuthState>();
    final uid = auth.userId;
    final refreshToken = auth.refreshToken;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          s.deleteAccountDialogTitle,
          style: const TextStyle(
            color: AppColors.error,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          s.deleteAccountDialogBody,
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
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              s.deleteBtn,
              style: const TextStyle(
                color: AppColors.error,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true ||
        !mounted ||
        !auth.isCurrentSession(_screenGeneration) ||
        auth.userId != uid ||
        auth.refreshToken != refreshToken)
      return;

    await _deleteAccount();
  }

  Future<void> _deleteAccount() async {
    if (_busy || !context.read<AuthState>().isCurrentSession(_screenGeneration))
      return;

    final s = context.stringsRead;
    final auth = context.read<AuthState>();
    final api = context.read<ApiClient>();
    final uid = auth.userId;
    final refreshToken = auth.refreshToken;
    bool sameSession() =>
        auth.isCurrentSession(_screenGeneration) &&
        auth.userId == uid &&
        auth.refreshToken == refreshToken;

    if (uid == null || uid.isEmpty) {
      _toast(s.sessionExpiredPleaseRelogin, isError: true);
      return;
    }

    setState(() => _deletingAccount = true);

    try {
      // Account deletion and Firebase cleanup must be handled by the backend.
      final res = await api.delete('/api/auth/me');

      if (res.statusCode != 200 && res.statusCode != 204) {
        throw Exception('HTTP ${res.statusCode}');
      }

      if (!sameSession()) return;

      final messenger = ScaffoldMessenger.of(context);
      await auth.logout(clearAvatar: true);

      if (!auth.isLoggedIn && auth.sessionGeneration == _screenGeneration + 1) {
        _toast(s.accountDeleted, messenger: messenger);
      }
    } catch (_) {
      if (mounted && sameSession())
        _toast(s.errorDeletingAccount, isError: true);
    } finally {
      if (mounted) {
        setState(() => _deletingAccount = false);
      }
    }
  }

  // Shared input decoration.
  InputDecoration _dec({
    required String label,
    required IconData icon,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: AppColors.textSecondary, fontSize: 14),
      prefixIcon: Icon(icon, color: AppColors.gold, size: 20),
      suffixIcon: suffix,
      filled: true,
      fillColor: AppColors.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.gold),
      ),
    );
  }

  Widget _passwordField({
    required TextEditingController controller,
    required String label,
    required bool hidden,
    required VoidCallback toggle,
  }) {
    return TextField(
      controller: controller,
      enabled: !_busy,
      obscureText: hidden,
      autocorrect: false,
      enableSuggestions: false,
      style: const TextStyle(color: AppColors.textPrimary, fontSize: 15),
      decoration: _dec(
        label: label,
        icon: Icons.lock_outline,
        suffix: IconButton(
          onPressed: _busy ? null : toggle,
          tooltip: hidden
              ? _tr('Show password', 'Passwort anzeigen', 'إظهار كلمة المرور')
              : _tr(
                  'Hide password',
                  'Passwort ausblenden',
                  'إخفاء كلمة المرور',
                ),
          icon: Icon(
            hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            color: AppColors.textSecondary,
            size: 21,
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String title, {bool danger = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        title,
        style: TextStyle(
          color: danger ? AppColors.error : AppColors.lightGold,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _card(List<Widget> children, {bool danger = false}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: AppGradients.darkSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: (danger ? AppColors.error : AppColors.gold).withValues(
            alpha: 0.25,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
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

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    final s = context.strings;

    final avatar = _avatarProvider(auth);
    final name = auth.name?.trim() ?? '';

    final initial = name.isNotEmpty
        ? name.characters.first.toUpperCase()
        : s.unknownUserInitial;

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          surfaceTintColor: Colors.transparent,
          foregroundColor: AppColors.gold,
          elevation: 0,
          centerTitle: true,
          title: Text(
            s.personalInfoTitle,
            style: const TextStyle(
              color: AppColors.gold,
              fontWeight: FontWeight.w700,
              fontSize: 19,
            ),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 24, 18, 36),
            children: [
              // Profile photo.
              Center(
                child: Column(
                  children: [
                    GestureDetector(
                      onTap: _busy ? null : _showPhotoOptions,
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
                              radius: 50,
                              backgroundColor: AppColors.card,
                              backgroundImage: avatar,
                              child: avatar == null
                                  ? Text(
                                      initial,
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
                              padding: const EdgeInsets.all(9),
                              decoration: BoxDecoration(
                                color: AppColors.gold,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppColors.background,
                                  width: 3,
                                ),
                              ),
                              child: const Icon(
                                Icons.camera_alt_outlined,
                                color: Colors.black,
                                size: 19,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      onPressed: _busy ? null : _showPhotoOptions,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.gold,
                      ),
                      icon: _uploadingPhoto
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.gold,
                              ),
                            )
                          : const Icon(Icons.photo_library_outlined, size: 19),
                      label: Text(
                        _uploadingPhoto ? s.uploading : s.changePhoto,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 28),

              // Personal information.
              _sectionTitle(
                _tr(
                  'PERSONAL DETAILS',
                  'PERSÖNLICHE DATEN',
                  'البيانات الشخصية',
                ),
              ),

              _card([
                TextField(
                  controller: _nameCtrl,
                  enabled: !_busy,
                  textCapitalization: TextCapitalization.words,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 15,
                  ),
                  decoration: _dec(
                    label: s.yourNameLabel,
                    icon: Icons.person_outline,
                  ),
                ),

                const SizedBox(height: 18),

                TextField(
                  readOnly: true,
                  controller: null,
                  decoration:
                      _dec(
                        label: s.emailLabel,
                        icon: Icons.email_outlined,
                        suffix: const Icon(
                          Icons.lock_outline,
                          color: AppColors.textSecondary,
                          size: 18,
                        ),
                      ).copyWith(
                        hintText: auth.email ?? '-',
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        hintStyle: const TextStyle(
                          color: AppColors.textSecondary,
                        ),
                      ),
                ),

                const SizedBox(height: 20),

                GoldButton(
                  text: s.saveNameBtn,
                  icon: Icons.save_outlined,
                  isLoading: _savingName,
                  onPressed: _busy ? null : _saveName,
                ),
              ]),

              const SizedBox(height: 30),

              // Password settings.
              _sectionTitle(_tr('SECURITY', 'SICHERHEIT', 'الأمان')),

              _card([
                Text(
                  s.changePasswordSectionTitle,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 20),

                _passwordField(
                  controller: _oldPassCtrl,
                  label: s.oldPasswordLabel,
                  hidden: _hideOld,
                  toggle: () {
                    setState(() => _hideOld = !_hideOld);
                  },
                ),

                const SizedBox(height: 14),

                _passwordField(
                  controller: _newPassCtrl,
                  label: s.newPasswordLabel,
                  hidden: _hideNew,
                  toggle: () {
                    setState(() => _hideNew = !_hideNew);
                  },
                ),

                PasswordStrengthMeter(
                  controller: _newPassCtrl,
                  email: context.read<AuthState>().email,
                ),

                const SizedBox(height: 14),

                _passwordField(
                  controller: _confirmPassCtrl,
                  label: _tr(
                    'Confirm new password',
                    'Neues Passwort bestätigen',
                    'تأكيد كلمة المرور الجديدة',
                  ),
                  hidden: _hideConfirm,
                  toggle: () {
                    setState(() => _hideConfirm = !_hideConfirm);
                  },
                ),

                const SizedBox(height: 22),

                GoldButton(
                  text: s.updatePasswordBtn,
                  icon: Icons.lock_reset,
                  isLoading: _savingPass,
                  onPressed: _busy ? null : _changePassword,
                ),
              ]),

              const SizedBox(height: 30),

              // Account deletion.
              _sectionTitle(s.dangerZoneTitle, danger: true),

              _card([
                Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.error,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        s.deletePermanentHint,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 18),

                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _confirmDeleteAccount,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.error,
                      side: const BorderSide(color: AppColors.error),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: _deletingAccount
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.error,
                            ),
                          )
                        : const Icon(Icons.delete_outline),
                    label: Text(
                      _deletingAccount ? s.deleting : s.deleteAccountBtn,
                    ),
                  ),
                ),
              ], danger: true),
            ],
          ),
        ),
      ),
    );
  }
}
