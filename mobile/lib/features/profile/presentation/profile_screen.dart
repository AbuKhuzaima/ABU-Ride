import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../shared/widgets/abu_app_bar.dart';
import '../../../shared/widgets/abu_button.dart';
import '../../../shared/widgets/status_badge.dart';
import '../../auth/session_manager.dart';

/// User account profile, appearance preferences, and secure session management screen.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  Future<void> _handleLogout(
      BuildContext context, SessionManager session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Logout'),
        content: const Text(
          'Are you sure you want to sign out? Your secure local authentication token will be cleared.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.statusError,
              foregroundColor: Colors.white,
            ),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await session.logout();
      if (context.mounted) {
        Navigator.of(context)
            .pushNamedAndRemoveUntil('/login', (route) => false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    return Consumer<SessionManager>(
      builder: (context, session, child) {
        final user = session.currentUser;
        final profile = session.driverProfile;

        return Scaffold(
          appBar: const AbuAppBar(title: 'Account Profile'),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.space16,
                vertical: AppTheme.space16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Profile Identity Header
                  Center(
                    child: Column(
                      children: [
                        CircleAvatar(
                          radius: 36,
                          backgroundColor: isDark
                              ? AppTheme.darkPrimary.withValues(alpha: 0.15)
                              : const Color(0xFFE8F5E9),
                          child: Icon(
                            Icons.person,
                            size: 42,
                            color: isDark
                                ? AppTheme.darkPrimary
                                : AppTheme.abuGreenDark,
                          ),
                        ),
                        const SizedBox(height: AppTheme.space12),
                        Text(
                          user?.fullName ?? 'ABU User',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            height: 24 / 18,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: AppTheme.space8),
                        if (user != null) StatusBadge.role(user.role),
                      ],
                    ),
                  ),

                  const SizedBox(height: AppTheme.space24),

                  // Institutional Credentials Section
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Institutional Credentials',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 20 / 14,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Edit Profile'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor:
                              isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                        ),
                        onPressed: () =>
                            _showEditProfileDialog(context, session),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.space8),

                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      side: BorderSide(
                        color: borderColor,
                        width: 1.0,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.space16,
                        vertical: AppTheme.space12,
                      ),
                      child: Column(
                        children: [
                          _buildDetailRow(
                            context,
                            'Email',
                            user?.email ?? 'N/A',
                            Icons.email_outlined,
                          ),
                          const Divider(height: AppTheme.space16),
                          _buildDetailRow(
                            context,
                            'Phone',
                            user?.phone ?? 'N/A',
                            Icons.phone_outlined,
                          ),
                          if (user?.matricNumber != null) ...[
                            const Divider(height: AppTheme.space16),
                            _buildDetailRow(
                              context,
                              'Matriculation No.',
                              user!.matricNumber!,
                              Icons.badge_outlined,
                            ),
                          ],
                          if (user?.staffNumber != null) ...[
                            const Divider(height: AppTheme.space16),
                            _buildDetailRow(
                              context,
                              'Staff ID',
                              user!.staffNumber!,
                              Icons.badge_outlined,
                            ),
                          ],
                          if (user?.department != null &&
                              user!.department!.isNotEmpty) ...[
                            const Divider(height: AppTheme.space16),
                            _buildDetailRow(
                              context,
                              'Department',
                              user.department!,
                              Icons.school_outlined,
                            ),
                          ],
                          if (user?.campusResidence != null &&
                              user!.campusResidence!.isNotEmpty) ...[
                            const Divider(height: AppTheme.space16),
                            _buildDetailRow(
                              context,
                              'Campus Residence',
                              user.campusResidence!,
                              Icons.apartment_outlined,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  // Driver Accreditation Details (If driver role)
                  if (session.isDriverRole) ...[
                    const SizedBox(height: AppTheme.space20),
                    Text(
                      'Driver Accreditation',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 20 / 14,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: AppTheme.space8),
                    Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                        side: BorderSide(
                          color: borderColor,
                          width: 1.0,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTheme.space16,
                          vertical: AppTheme.space12,
                        ),
                        child: Column(
                          children: [
                            _buildDetailRow(
                              context,
                              'Accreditation Status',
                              profile?.approvalStatus ?? 'UNPROVISIONED',
                              Icons.verified_outlined,
                            ),
                            if (profile != null) ...[
                              const Divider(height: AppTheme.space16),
                              _buildDetailRow(
                                context,
                                'Vehicle Category',
                                profile.vehicleCategory,
                                Icons.electric_rickshaw,
                              ),
                              const Divider(height: AppTheme.space16),
                              _buildDetailRow(
                                context,
                                'Plate Number',
                                profile.vehicleDetails.plateNumber,
                                Icons.pin_outlined,
                              ),
                              const Divider(height: AppTheme.space16),
                              _buildDetailRow(
                                context,
                                'Campuses',
                                profile.authorizedCampuses.join(', '),
                                Icons.map_outlined,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: AppTheme.space20),

                  // Appearance / Theme Preference Selector Card
                  _buildThemeSelectorCard(context),

                  const SizedBox(height: AppTheme.space20),

                  // Ride History Card
                  Text(
                    'Ride History',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 20 / 14,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppTheme.space8),
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      side: BorderSide(
                        color: borderColor,
                        width: 1.0,
                      ),
                    ),
                    child: InkWell(
                      onTap: () {
                        Navigator.of(context).pushNamed('/history');
                      },
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      child: Padding(
                        padding: const EdgeInsets.all(AppTheme.space16),
                        child: Row(
                          children: [
                            Icon(
                              Icons.history,
                              size: 24,
                              color: isDark
                                  ? AppTheme.darkPrimary
                                  : AppTheme.abuGreen,
                            ),
                            const SizedBox(width: AppTheme.space12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'View Ride History',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      height: 18 / 13,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Review your past campus trips, fares, and driver ratings.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w400,
                                      height: 16 / 12,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              size: 20,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: AppTheme.space20),

                  // Session Security Information
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: isDark
                        ? AppTheme.darkSurfaceVariant
                        : AppTheme.neutralSurfaceVariant,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      side: BorderSide(
                        color: borderColor,
                        width: 1.0,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppTheme.space12),
                      child: Row(
                        children: [
                          Icon(
                            Icons.security,
                            size: 20,
                            color: isDark
                                ? AppTheme.darkPrimary
                                : AppTheme.abuGreenDark,
                          ),
                          const SizedBox(width: AppTheme.space12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Encrypted Session Active',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    height: 16 / 12,
                                    color: isDark
                                        ? AppTheme.darkPrimary
                                        : AppTheme.abuGreenDark,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'JWT authenticated. Bearer token secured via device keystore.',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w400,
                                    height: 15 / 11,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: AppTheme.space32),

                  // Logout Action
                  AbuButton.danger(
                    label: 'Sign Out',
                    icon: Icons.logout,
                    onPressed: () => _handleLogout(context, session),
                  ),

                  const SizedBox(height: AppTheme.space20),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildThemeSelectorCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    final themeProvider = Provider.of<ThemeProvider?>(context);
    final currentMode = themeProvider?.themeMode ?? ThemeMode.system;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Appearance',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            height: 20 / 14,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: AppTheme.space8),
        Card(
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            side: BorderSide(
              color: borderColor,
              width: 1.0,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppTheme.space12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _buildThemeOption(
                        context: context,
                        mode: ThemeMode.system,
                        label: 'System',
                        icon: Icons.brightness_auto,
                        isSelected: currentMode == ThemeMode.system,
                        onTap: () =>
                            themeProvider?.setThemeMode(ThemeMode.system),
                      ),
                    ),
                    const SizedBox(width: AppTheme.space8),
                    Expanded(
                      child: _buildThemeOption(
                        context: context,
                        mode: ThemeMode.light,
                        label: 'Light',
                        icon: Icons.light_mode,
                        isSelected: currentMode == ThemeMode.light,
                        onTap: () =>
                            themeProvider?.setThemeMode(ThemeMode.light),
                      ),
                    ),
                    const SizedBox(width: AppTheme.space8),
                    Expanded(
                      child: _buildThemeOption(
                        context: context,
                        mode: ThemeMode.dark,
                        label: 'Dark',
                        icon: Icons.dark_mode,
                        isSelected: currentMode == ThemeMode.dark,
                        onTap: () =>
                            themeProvider?.setThemeMode(ThemeMode.dark),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildThemeOption({
    required BuildContext context,
    required ThemeMode mode,
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    final selectedBg = isDark
        ? AppTheme.darkPrimary.withValues(alpha: 0.15)
        : AppTheme.abuGreen.withValues(alpha: 0.08);
    final unselectedBg = Theme.of(context).cardTheme.color ??
        (isDark ? AppTheme.darkSurface : Colors.white);

    final selectedBorder = isDark ? AppTheme.darkPrimary : AppTheme.abuGreen;
    final unselectedBorder =
        isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    final activeColor = isDark ? AppTheme.darkPrimary : AppTheme.abuGreenDark;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48.0),
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space8,
          vertical: AppTheme.space8,
        ),
        decoration: BoxDecoration(
          color: isSelected ? selectedBg : unselectedBg,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(
            color: isSelected ? selectedBorder : unselectedBorder,
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              color: isSelected ? activeColor : colorScheme.onSurfaceVariant,
              size: 20,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                color: isSelected ? activeColor : colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditProfileDialog(
      BuildContext context, SessionManager session) async {
    final user = session.currentUser;
    if (user == null) return;

    final nameController = TextEditingController(text: user.fullName);
    final deptController = TextEditingController(text: user.department ?? '');
    final residenceController =
        TextEditingController(text: user.campusResidence ?? '');
    String? localError;
    bool isSaving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final colorScheme = Theme.of(ctx).colorScheme;

            return AlertDialog(
              title: const Text(
                'Edit Profile',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Full Name',
                        prefixIcon: Icon(Icons.person_outline, size: 20),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: AppTheme.space12),
                    TextField(
                      controller: deptController,
                      decoration: const InputDecoration(
                        labelText: 'Department / Faculty',
                        prefixIcon: Icon(Icons.school_outlined, size: 20),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: AppTheme.space12),
                    TextField(
                      controller: residenceController,
                      decoration: const InputDecoration(
                        labelText: 'Campus Residence / Hall',
                        prefixIcon: Icon(Icons.apartment_outlined, size: 20),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: AppTheme.space12),
                    Container(
                      padding: const EdgeInsets.all(AppTheme.space8),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppTheme.darkSurfaceVariant
                            : AppTheme.neutralSurfaceVariant,
                        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.lock_outline,
                              size: 14, color: colorScheme.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Email, Phone, Role, and ID are institutional and cannot be altered here.',
                              style: TextStyle(
                                fontSize: 10,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (localError != null) ...[
                      const SizedBox(height: AppTheme.space8),
                      Text(
                        localError!,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? AppTheme.darkStatusError
                              : AppTheme.statusError,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(88, 48)),
                  onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(100, 48),
                    backgroundColor:
                        isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (nameController.text.trim().isEmpty) {
                            setState(() {
                              localError = 'Full name cannot be empty.';
                            });
                            return;
                          }
                          setState(() {
                            isSaving = true;
                            localError = null;
                          });
                          try {
                            final ok = await session.updateProfile(
                              fullName: nameController.text.trim(),
                              department: deptController.text.trim(),
                              campusResidence: residenceController.text.trim(),
                            );
                            if (ok && ctx.mounted) {
                              Navigator.of(ctx).pop();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content:
                                        Text('Profile updated successfully.'),
                                  ),
                                );
                              }
                            } else {
                              setState(() {
                                isSaving = false;
                                localError = session.errorMessage ??
                                    'Failed to update profile.';
                              });
                            }
                          } catch (e) {
                            setState(() {
                              isSaving = false;
                              localError = e.toString();
                            });
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      : const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDetailRow(
      BuildContext context, String label, String value, IconData icon) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: AppTheme.space8),
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w400,
            height: 18 / 13,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const Spacer(),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 18 / 13,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}
