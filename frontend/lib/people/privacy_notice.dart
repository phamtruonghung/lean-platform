/// The privacy notice's facts as the API serves them
/// (`GET /api/auth/privacy-notice`, `GET /api/people/privacy-notice`; Law
/// 91/2025). A value the administrator has not entered is null (retention: an
/// empty list); the Screen shows a placeholder for it and never supplies a
/// legal fact of its own.
library;

import 'package:flutter/foundation.dart';

@immutable
class RetentionRow {
  const RetentionRow({required this.category, required this.period});

  final String category;
  final String period;
}

@immutable
class PrivacyNotice {
  const PrivacyNotice({
    required this.version,
    this.companyLegalName,
    this.companyAddress,
    this.contactName,
    this.contactEmail,
    this.contactPhone,
    this.retention = const <RetentionRow>[],
  });

  final int version;
  final String? companyLegalName;
  final String? companyAddress;
  final String? contactName;
  final String? contactEmail;
  final String? contactPhone;
  final List<RetentionRow> retention;

  factory PrivacyNotice.fromJson(Map<String, dynamic> json) {
    final contact = json['dataProtectionContact'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final rows = json['retention'] as List<dynamic>? ?? const <dynamic>[];
    return PrivacyNotice(
      version: (json['version'] as num?)?.toInt() ?? 1,
      companyLegalName: _text(json['companyLegalName']),
      companyAddress: _text(json['companyAddress']),
      contactName: _text(contact['name']),
      contactEmail: _text(contact['email']),
      contactPhone: _text(contact['phone']),
      retention: [
        for (final row in rows)
          RetentionRow(
            category: (row as Map<String, dynamic>)['category'] as String? ?? '',
            period: row['period'] as String? ?? '',
          ),
      ],
    );
  }

  static String? _text(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
