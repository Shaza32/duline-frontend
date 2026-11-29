import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../localization/strings_ext.dart';

class DulineBottomNav extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const DulineBottomNav({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  String _homeLabel(BuildContext context) {
    switch (Localizations.localeOf(context).languageCode) {
      case 'de':
        return 'Startseite';
      case 'ar':
        return 'الرئيسية';
      default:
        return 'Home';
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            children: [
              _navItem(
                index: 0,
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
                label: _homeLabel(context),
              ),
              _navItem(
                index: 1,
                icon: Icons.checklist_outlined,
                selectedIcon: Icons.checklist_rounded,
                label: s.navTasks,
              ),
              _navItem(
                index: 2,
                icon: Icons.person_outline,
                selectedIcon: Icons.person_rounded,
                label: s.navProfile,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem({
    required int index,
    required IconData icon,
    required IconData selectedIcon,
    required String label,
  }) {
    final selected = selectedIndex == index;

    final color = selected ? AppColors.gold : AppColors.textSecondary;

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onSelected(index),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: 58,
                    height: 36,
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.gold.withValues(alpha: 0.12)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      selected ? selectedIcon : icon,
                      color: color,
                      size: 25,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 6),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: selected ? 20 : 0,
                    height: 3,
                    decoration: BoxDecoration(
                      color: AppColors.gold,
                      borderRadius: BorderRadius.circular(10),
                    ),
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
