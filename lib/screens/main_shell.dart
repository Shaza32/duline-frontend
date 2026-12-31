import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/auth_state.dart';
import '../services/api_client.dart';
import '../localization/strings_ext.dart';

import '../theme/app_colors.dart';
import '../theme/app_gradients.dart';

import '../widgets/duline_bottom_nav.dart';
import '../widgets/gold_button.dart';
import '../widgets/update_notice.dart';

import 'home/home_screen.dart';
import 'tasks/my_tasks_screen.dart';
import 'groups/group_tasks_screen.dart';
import 'profile_screen.dart';
import 'duline_tour.dart';
import 'first_video.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late final AuthState _auth;
  late int _generation;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthState>();
    _generation = _auth.sessionGeneration;
    _auth.addListener(_onAuthChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final session = _generation;
      await _offerTour();
      if (mounted && _auth.isCurrentSession(session)) {
        await checkDulineUpdate(context, () => mounted && _auth.isLoggedIn &&
            _auth.isCurrentSession(session) && _index == 0 && _selectedGroupId == null);
      }
    });
  }

  Future<void> _offerTour() async {
    if (!mounted || !_auth.isLoggedIn) return;
    const disabled = bool.fromEnvironment('DULINE_DISABLE_TOUR');
    final uid = _auth.userId;
    final generation = _auth.sessionGeneration;
    if (disabled || uid == null || uid.isEmpty) return;
    bool current() => mounted && _auth.isCurrentSession(generation) &&
        _auth.userId == uid && ModalRoute.of(context)?.isCurrent == true;
    if (!current() || _index != 0 || _selectedGroupId != null) return;
    if (!await claimIntro(current)) return;
    if (!mounted || !current() || _index != 0 || _selectedGroupId != null) return;
    final tour = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const FirstVideo(), fullscreenDialog: true),
    );
    if (!mounted || !current()) return;
    await DulineTour.remember(uid);
    if (!mounted || !current() || tour != true) return;
    final result = await DulineTour.open(context, offerGroup: _auth.groups.isEmpty);
    if (!mounted || !_auth.isCurrentSession(generation)) return;
    await DulineTour.remember(uid);
    if (!mounted || !current() || result != TourExit.group ||
        _index != 0 || _selectedGroupId != null) return;
    await _openJoinCreateDialog(context);
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final changed = _generation != _auth.sessionGeneration;
    final removed =
        _selectedGroupId != null &&
        !_auth.groups.any((g) => g.id == _selectedGroupId);
    if (!changed && !removed) return;
    setState(() {
      _generation = _auth.sessionGeneration;
      if (changed) _index = 0;
      _selectedGroupId = null;
      _selectedGroupName = null;
    });
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthChanged);
    super.dispose();
  }

  int? _selectedGroupId;
  String? _selectedGroupName;

  void openGroup(int groupId, String groupName) {
    if (!_auth.isCurrentSession(_generation) ||
        !_auth.groups.any((g) => g.id == groupId))
      return;
    setState(() {
      _index = 0;
      _selectedGroupId = groupId;
      _selectedGroupName = groupName;
    });
  }

  void closeGroup() {
    setState(() {
      _selectedGroupId = null;
      _selectedGroupName = null;
    });
  }

  void _onTabSelected(int index) {
    setState(() {
      if (index == 0) {
        _selectedGroupId = null;
        _selectedGroupName = null;
      }

      _index = index;
    });
  }

  String _title(BuildContext context) {
    final s = context.strings;

    if (_index == 0) {
      return _selectedGroupName ?? 'DULINE';
    }

    if (_index == 1) {
      return s.myTasks;
    }

    return s.titleProfile;
  }

  void _toast(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.card,
        content: Text(
          message,
          style: const TextStyle(color: AppColors.textPrimary),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _openJoinCreateDialog(BuildContext context) async {
    final s = context.stringsRead;
    final generation = _auth.sessionGeneration;
    if (!_auth.isCurrentSession(generation)) return;

    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _JoinCreateGroupDialog(generation: generation),
    );

    if (!mounted || !_auth.isCurrentSession(generation)) return;

    if (result == 'joined') {
      _toast(s.joinedSuccessfully);
    } else if (result == 'created') {
      _toast(s.createdSuccessfully);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();
    final s = context.strings;

    if (!auth.isLoggedIn) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: Text(
            s.pleaseLoginAgain,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    final groupsPage = _selectedGroupId == null
        ? HomeScreen(
            onOpenGroup: openGroup,
            onAddGroup: () => _openJoinCreateDialog(context),
          )
        : GroupTasksScreen(
            key: ValueKey(_selectedGroupId),
            groupId: _selectedGroupId!,
            groupName: _selectedGroupName,
          );

    final pages = <Widget>[
      groupsPage,
      const MyTasksScreen(),
      const ProfileScreen(),
    ];

    final showBack = _index == 0 && _selectedGroupId != null;

    final isHome = _index == 0 && !showBack;

    final avatarUrl = auth.avatarUrl;
    final localPath = auth.profileImagePath;

    ImageProvider? avatarProvider;

    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      avatarProvider = NetworkImage(avatarUrl);
    } else if (localPath != null &&
        localPath.isNotEmpty &&
        File(localPath).existsSync()) {
      avatarProvider = FileImage(File(localPath));
    }

    final userName = auth.name?.trim() ?? '';

    final initial = userName.isNotEmpty
        ? userName.characters.first.toUpperCase()
        : s.unknownUserInitial;

    return Theme(
      data: Theme.of(context).copyWith(
        scaffoldBackgroundColor: AppColors.background,
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.background,
          foregroundColor: AppColors.gold,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
      ),
      child: Scaffold(
        backgroundColor: AppColors.background,

        // Profile has its own app bar.
        appBar: _index == 2
            ? null
            : AppBar(
                backgroundColor: AppColors.background,
                surfaceTintColor: Colors.transparent,
                automaticallyImplyLeading: false,
                toolbarHeight: 64,
                centerTitle: !isHome,

                leading: showBack
                    ? IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).backButtonTooltip,
                        icon: const Icon(
                          Icons.arrow_back,
                          color: AppColors.gold,
                        ),
                        onPressed: closeGroup,
                      )
                    : null,

                title: ShaderMask(
                  shaderCallback: (bounds) =>
                      AppGradients.gold.createShader(bounds),
                  child: Text(
                    _title(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: isHome ? 25 : 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: isHome ? 3 : 0.5,
                    ),
                  ),
                ),

                actions: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 12),
                    child: IconButton(
                      tooltip: s.titleProfile,
                      onPressed: () => _onTabSelected(2),
                      icon: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.gold.withValues(alpha: 0.65),
                          ),
                        ),
                        child: CircleAvatar(
                          radius: 17,
                          backgroundColor: AppColors.card,
                          backgroundImage: avatarProvider,
                          child: avatarProvider == null
                              ? Text(
                                  initial,
                                  style: const TextStyle(
                                    color: AppColors.gold,
                                    fontWeight: FontWeight.bold,
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ],

                bottom: const PreferredSize(
                  preferredSize: Size.fromHeight(1),
                  child: Divider(
                    height: 1,
                    thickness: 1,
                    color: AppColors.border,
                  ),
                ),
              ),

        body: SafeArea(
          bottom: false,
          child: Material(
            color: AppColors.background,
            child: IndexedStack(
              key: ValueKey(auth.sessionGeneration),
              index: _index,
              children: pages,
            ),
          ),
        ),

        bottomNavigationBar: DulineBottomNav(
          selectedIndex: _index,
          onSelected: _onTabSelected,
        ),
      ),
    );
  }
}

// Independent dialog for joining and creating groups.
class _JoinCreateGroupDialog extends StatefulWidget {
  final int generation;
  const _JoinCreateGroupDialog({required this.generation});

  @override
  State<_JoinCreateGroupDialog> createState() => _JoinCreateGroupDialogState();
}

class _JoinCreateGroupDialogState extends State<_JoinCreateGroupDialog> {
  final _joinController = TextEditingController();
  final _createController = TextEditingController();

  bool _loading = false;
  bool _joining = false;

  String? _error;
  bool _unconfirmed = false;
  bool _completed = false;
  late final AuthState _auth;

  bool get _current => mounted && _auth.isCurrentSession(widget.generation);
  bool get _disabled => _loading || !_current || _unconfirmed || _completed;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthState>();
    _auth.addListener(_onAuthChanged);
  }

  void _onAuthChanged() {
    if (!mounted || _current) return;
    setState(() {
      _loading = false;
      _joinController.clear();
      _createController.clear();
    });
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthChanged);
    _joinController.dispose();
    _createController.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool join}) async {
    if (_disabled || ModalRoute.of(context)?.isCurrent != true) return;

    final s = context.stringsRead;

    final value = join
        ? _joinController.text.trim()
        : _createController.text.trim();

    if (value.isEmpty) {
      setState(() {
        _error = join ? s.enterInviteCode : s.enterGroupName;
      });
      return;
    }

    final api = context.read<ApiClient>();
    FocusScope.of(context).unfocus();

    setState(() {
      _loading = true;
      _joining = join;
      _error = null;
    });

    try {
      final response = await api.post(
        join ? '/api/groups/join' : '/api/groups',
        body: join ? {'code': value} : {'name': value},
      );

      if (!_current) return;

      if (response.statusCode != 200 && response.statusCode != 201) {
        throw Exception('HTTP ${response.statusCode}');
      }

      final groupsResponse = await api.get('/api/groups/my');

      if (!_current) return;

      if (groupsResponse.statusCode != 200) {
        throw Exception('HTTP ${groupsResponse.statusCode}');
      }

      await _auth.setGroupsFromJson(groupsResponse.body);

      if (!_current) return;

      // A completed request must never pop a different route or be repeated.
      setState(() => _completed = true);
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(join ? 'joined' : 'created');
      }
    } catch (_) {
      if (!_current) return;

      setState(() {
        _unconfirmed = true;
        _error = join ? s.joinFailedPrefix : s.createFailedPrefix;
      });
    } finally {
      if (_current) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  InputDecoration _decoration(String hint, IconData icon) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.textSecondary),
      prefixIcon: Icon(icon, color: AppColors.gold),
      filled: true,
      fillColor: AppColors.card,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.gold),
      ),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;

    return PopScope(
      canPop: !_loading,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: AppColors.gold.withValues(alpha: 0.3)),
        ),

        title: Text(
          s.addGroupTitle,
          style: const TextStyle(
            color: AppColors.lightGold,
            fontWeight: FontWeight.bold,
          ),
        ),

        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_current && _completed) ...[
                  Text(
                    _joining ? s.joinedSuccessfully : s.createdSuccessfully,
                    style: const TextStyle(color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 14),
                ],
                if (!_current || _error != null) ...[
                  Text(
                    !_current ? s.pleaseLoginAgain : _error!,
                    style: const TextStyle(color: AppColors.error),
                  ),
                  const SizedBox(height: 14),
                ],

                Text(
                  s.joinByCodeTitle,
                  style: const TextStyle(
                    color: AppColors.lightGold,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 12),

                TextField(
                  controller: _joinController,
                  enabled: !_disabled,
                  textCapitalization: TextCapitalization.characters,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: _decoration(s.inviteCodeHint, Icons.key_outlined),
                ),

                const SizedBox(height: 14),

                GoldButton(
                  text: s.joinBtn,
                  icon: Icons.group_add_outlined,
                  isLoading: _loading && _joining,
                  onPressed: _disabled ? null : () => _submit(join: true),
                ),

                const SizedBox(height: 22),

                const Divider(color: AppColors.border),

                const SizedBox(height: 18),

                Text(
                  s.createNewGroupTitle,
                  style: const TextStyle(
                    color: AppColors.lightGold,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 12),

                TextField(
                  controller: _createController,
                  enabled: !_disabled,
                  maxLength: 255,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: _decoration(
                    s.groupNameHint,
                    Icons.groups_outlined,
                  ),
                ),

                const SizedBox(height: 10),

                GoldButton(
                  text: s.createBtn,
                  icon: Icons.add,
                  isLoading: _loading && !_joining,
                  onPressed: _disabled ? null : () => _submit(join: false),
                ),
              ],
            ),
          ),
        ),

        actions: [
          TextButton(
            onPressed: _loading
                ? null
                : () {
                    if (ModalRoute.of(context)?.isCurrent == true) {
                      Navigator.of(context).pop();
                    }
                  },
            child: Text(
              s.closeBtn,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
