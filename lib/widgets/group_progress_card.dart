import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_gradients.dart';

class GroupProgressCard extends StatelessWidget {
  final String groupName;
  final String role;
  final int? totalTasks;
  final int? completedTasks;
  final String totalLabel;
  final String completedLabel;
  final String pendingLabel;
  final String progressLabel;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  const GroupProgressCard({
    super.key,
    required this.groupName,
    required this.role,
    required this.totalTasks,
    required this.completedTasks,
    required this.totalLabel,
    required this.completedLabel,
    required this.pendingLabel,
    required this.progressLabel,
    required this.onTap,
    this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final hasData = totalTasks != null && completedTasks != null;

    final total = totalTasks ?? 0;
    final completed = completedTasks ?? 0;
    final pending = total - completed;

    final double progress = total == 0
        ? 0.0
        : (completed / total).clamp(0.0, 1.0).toDouble();

    final percentage = (progress * 100).round();

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        gradient: AppGradients.darkSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.24)),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Group header
                Row(
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: AppColors.gold.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: AppColors.gold.withValues(alpha: 0.20),
                        ),
                      ),
                      child: const Icon(
                        Icons.groups_outlined,
                        color: AppColors.gold,
                        size: 27,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            groupName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.lightGold,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            role,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onMore != null)
                      IconButton(
                        onPressed: onMore,
                        icon: const Icon(
                          Icons.more_vert,
                          color: AppColors.gold,
                        ),
                      ),
                    const Icon(Icons.chevron_right, color: AppColors.gold),
                  ],
                ),

                const SizedBox(height: 16),

                const Divider(color: AppColors.border, height: 1),

                const SizedBox(height: 16),

                // Task statistics
                Row(
                  children: [
                    Expanded(
                      child: _buildStat(
                        totalLabel,
                        hasData ? '$total' : '—',
                        AppColors.lightGold,
                      ),
                    ),
                    Expanded(
                      child: _buildStat(
                        completedLabel,
                        hasData ? '$completed' : '—',
                        AppColors.success,
                      ),
                    ),
                    Expanded(
                      child: _buildStat(
                        pendingLabel,
                        hasData ? '$pending' : '—',
                        AppColors.warning,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                // Progress label
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      progressLabel,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    Text(
                      hasData ? '$percentage%' : '—',
                      style: const TextStyle(
                        color: AppColors.gold,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 8),

                // Progress bar
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: hasData ? progress : 0.0,
                    minHeight: 6,
                    backgroundColor: AppColors.border,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppColors.gold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStat(String label, String value, Color color) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 23,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
      ],
    );
  }
}
