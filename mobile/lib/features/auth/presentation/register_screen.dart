import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/errors/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/abu_app_bar.dart';
import '../../../shared/widgets/abu_button.dart';
import '../../../shared/widgets/abu_text_field.dart';
import '../../../shared/widgets/error_banner.dart';
import '../session_manager.dart';

/// Registration screen for public passengers (Students and Staff only).
/// Explicitly forbids and prevents self-assignment of DRIVER or ADMIN roles.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();

  final _fullNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _identifierNumberController =
      TextEditingController(); // Matric or Staff ID
  final _residenceController = TextEditingController();

  String _selectedRole = 'STUDENT'; // Exclusively 'STUDENT' or 'STAFF'
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _fullNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    _identifierNumberController.dispose();
    _residenceController.dispose();
    super.dispose();
  }

  Future<void> _handleRegister() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final sessionManager = context.read<SessionManager>();

    try {
      await sessionManager.register(
        fullName: _fullNameController.text,
        email: _emailController.text,
        phone: _phoneController.text,
        password: _passwordController.text,
        role: _selectedRole,
        matricNumber: _selectedRole == 'STUDENT'
            ? _identifierNumberController.text
            : null,
        staffNumber:
            _selectedRole == 'STAFF' ? _identifierNumberController.text : null,
        campusResidence: _residenceController.text,
      );

      if (!mounted) return;

      // Show success dialog
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Registration Successful'),
          content: const Text(
            'Your ABU Ride passenger account has been created successfully. You can now sign in with your credentials.',
          ),
          actions: [
            ElevatedButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).pop(); // Back to Login
              },
              child: const Text('Proceed to Sign In'),
            ),
          ],
        ),
      );
    } on ApiException catch (e) {
      setState(() {
        _errorMessage = e.message;
      });
    } catch (_) {
      setState(() {
        _errorMessage =
            'Registration failed. Please check your network connection.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isStudent = _selectedRole == 'STUDENT';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final primaryColor = colorScheme.primary;

    return Scaffold(
      appBar: const AbuAppBar(title: 'Passenger Registration'),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_errorMessage != null)
                  ErrorBanner(
                    message: _errorMessage!,
                    onDismiss: () => setState(() => _errorMessage = null),
                  ),

                // Institutional Role Selector (STUDENT or STAFF only)
                Text(
                  'Institutional Affiliation',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),

                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: const Text('Student'),
                        selected: _selectedRole == 'STUDENT',
                        selectedColor: primaryColor.withValues(alpha: 0.15),
                        labelStyle: TextStyle(
                          color: _selectedRole == 'STUDENT'
                              ? (isDark
                                  ? AppTheme.darkPrimary
                                  : AppTheme.abuGreenDark)
                              : colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (selected) {
                          if (selected) {
                            setState(() {
                              _selectedRole = 'STUDENT';
                              _identifierNumberController.clear();
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ChoiceChip(
                        label: const Text('Staff'),
                        selected: _selectedRole == 'STAFF',
                        selectedColor: primaryColor.withValues(alpha: 0.15),
                        labelStyle: TextStyle(
                          color: _selectedRole == 'STAFF'
                              ? (isDark
                                  ? AppTheme.darkPrimary
                                  : AppTheme.abuGreenDark)
                              : colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (selected) {
                          if (selected) {
                            setState(() {
                              _selectedRole = 'STAFF';
                              _identifierNumberController.clear();
                            });
                          }
                        },
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                AbuTextField(
                  controller: _fullNameController,
                  label: 'Full Name',
                  hint: 'e.g. Fatima Usman',
                  prefixIcon: Icons.person_outline,
                  validator: (val) {
                    if (val == null || val.trim().length < 3) {
                      return 'Full name must be at least 3 characters.';
                    }
                    return null;
                  },
                ),

                const SizedBox(height: 14),

                AbuTextField(
                  controller: _emailController,
                  label: 'Institutional or Personal Email',
                  hint: 'e.g. fatima@abu.edu.ng',
                  prefixIcon: Icons.email_outlined,
                  keyboardType: TextInputType.emailAddress,
                  validator: (val) {
                    if (val == null ||
                        !val.contains('@') ||
                        !val.contains('.')) {
                      return 'Please enter a valid email address.';
                    }
                    return null;
                  },
                ),

                const SizedBox(height: 14),

                AbuTextField(
                  controller: _phoneController,
                  label: 'Nigerian Phone Number',
                  hint: 'e.g. 08031234567 or +2348031234567',
                  prefixIcon: Icons.phone_outlined,
                  keyboardType: TextInputType.phone,
                  validator: (val) {
                    if (val == null || val.trim().length < 10) {
                      return 'Please enter a valid phone number.';
                    }
                    return null;
                  },
                ),

                const SizedBox(height: 14),

                AbuTextField(
                  controller: _identifierNumberController,
                  label: isStudent ? 'Matriculation Number' : 'Staff ID Number',
                  hint: isStudent ? 'e.g. U22CS1010' : 'e.g. STF/2020/1234',
                  prefixIcon: Icons.badge_outlined,
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return isStudent
                          ? 'Matriculation number is required.'
                          : 'Staff ID number is required.';
                    }
                    return null;
                  },
                ),

                const SizedBox(height: 14),

                AbuTextField(
                  controller: _residenceController,
                  label: 'Campus Residence / Department (Optional)',
                  hint: isStudent
                      ? 'e.g. Amina Hall, Samaru'
                      : 'e.g. Faculty of Science',
                  prefixIcon: Icons.home_work_outlined,
                ),

                const SizedBox(height: 14),

                AbuTextField(
                  controller: _passwordController,
                  label: 'Password',
                  hint: 'At least 8 characters',
                  obscureText: _obscurePassword,
                  prefixIcon: Icons.lock_outline,
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off
                          : Icons.visibility,
                      size: 20,
                      color: isDark
                          ? AppTheme.darkTextSecondary
                          : AppTheme.textSecondary,
                    ),
                    tooltip:
                        _obscurePassword ? 'Show password' : 'Hide password',
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
                  ),
                  validator: (val) {
                    if (val == null || val.length < 8) {
                      return 'Password must be at least 8 characters.';
                    }
                    return null;
                  },
                ),

                const SizedBox(height: 24),

                AbuButton(
                  label: 'Create Account',
                  onPressed: _handleRegister,
                  isLoading: _isLoading,
                ),

                const SizedBox(height: 16),

                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF422006)
                        : AppTheme.abuGold.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark
                          ? AppTheme.darkSecondary
                          : AppTheme.abuGold.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        size: 16,
                        color: isDark
                            ? AppTheme.darkSecondary
                            : const Color(0xFF8A6D00),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Public registration cannot grant Driver or Admin roles. ABU commercial drivers are verified through ABU-authorised administration.',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark
                                ? const Color(0xFFFDE68A)
                                : const Color(0xFF5A4700),
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
