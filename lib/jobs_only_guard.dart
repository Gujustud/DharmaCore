import 'package:flutter/material.dart';

import 'app_sections.dart';
import 'auth_service.dart';
import 'jobs_screen.dart';

/// Blocks quote screens when the user cannot see Quotes.
void guardQuotesAccess(BuildContext context) {
  if (AuthService.instance.canSeeSection(AppSection.quotes)) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Your account cannot access quotes.')),
    );
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const JobsScreen()),
      );
    }
  });
}
