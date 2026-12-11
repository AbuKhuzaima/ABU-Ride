/// User representation matching OpenAPI 3.1.0 `User` schema.
class UserModel {
  final String id;
  final String fullName;
  final String email;
  final String phone;
  final String role; // STUDENT, STAFF, DRIVER, ADMIN
  final String? matricNumber;
  final String? staffNumber;
  final String? campusResidence;
  final String? department;
  final bool isActive;
  final DateTime? createdAt;

  const UserModel({
    required this.id,
    required this.fullName,
    required this.email,
    required this.phone,
    required this.role,
    this.matricNumber,
    this.staffNumber,
    this.campusResidence,
    this.department,
    this.isActive = true,
    this.createdAt,
  });

  bool get isStudent => role == 'STUDENT';
  bool get isStaff => role == 'STAFF';
  bool get isDriver => role == 'DRIVER';
  bool get isAdmin => role == 'ADMIN';

  factory UserModel.fromJson(Map<String, dynamic> json) {
    DateTime? parsedCreatedAt;
    if (json['created_at'] != null) {
      try {
        parsedCreatedAt = DateTime.parse(json['created_at'] as String);
      } catch (_) {}
    }

    return UserModel(
      id: json['id'] as String? ?? '',
      fullName: json['full_name'] as String? ?? '',
      email: json['email'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      role: json['role'] as String? ?? 'STUDENT',
      matricNumber: json['matric_number'] as String?,
      staffNumber: json['staff_number'] as String?,
      campusResidence: json['campus_residence'] as String?,
      department: json['department'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      createdAt: parsedCreatedAt,
    );
  }

  UserModel copyWith({
    String? fullName,
    String? campusResidence,
    String? department,
  }) {
    return UserModel(
      id: id,
      fullName: fullName ?? this.fullName,
      email: email,
      phone: phone,
      role: role,
      matricNumber: matricNumber,
      staffNumber: staffNumber,
      campusResidence: campusResidence ?? this.campusResidence,
      department: department ?? this.department,
      isActive: isActive,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'full_name': fullName,
      'email': email,
      'phone': phone,
      'role': role,
      'matric_number': matricNumber,
      'staff_number': staffNumber,
      'campus_residence': campusResidence,
      if (department != null) 'department': department,
      'is_active': isActive,
      'created_at': createdAt?.toIso8601String(),
    };
  }

  @override
  String toString() => 'UserModel($id, $fullName, $role)';
}
