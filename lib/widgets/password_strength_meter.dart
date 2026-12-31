import 'package:flutter/material.dart';

import '../localization/password_strings.dart';
import '../services/password_rules.dart';
import '../theme/app_colors.dart';

/// Bar and label under a new-password field. Rebuilds as the user types.
class PasswordStrengthMeter extends StatelessWidget {
  final TextEditingController controller;
  final String? email;

  const PasswordStrengthMeter({
    super.key,
    required this.controller,
    this.email,
  });

  @override
  Widget build(BuildContext context) {
    final strings = PasswordStrings.of(context);

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final text = value.text;
        if (text.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              strings.hint,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          );
        }

        final issue = checkPassword(text, email: email);
        final strength = passwordStrength(text, email: email);
        final (fill, color) = switch (strength) {
          PasswordStrength.weak => (0.33, AppColors.error),
          PasswordStrength.fair => (0.66, AppColors.warning),
          PasswordStrength.strong => (1.0, AppColors.success),
        };

        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        key: const Key('password-strength-bar'),
                        value: fill,
                        minHeight: 5,
                        color: color,
                        backgroundColor: AppColors.border,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    strings.strength(strength),
                    key: const Key('password-strength-label'),
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              if (issue != null && issue != PasswordIssue.required)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    strings.issue(issue),
                    style: const TextStyle(
                      color: AppColors.error,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
