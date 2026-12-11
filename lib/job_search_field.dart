import 'package:flutter/material.dart';

/// Type-to-search job picker (PocketBase `jobs` records).
class JobSearchField extends StatelessWidget {
  final List<dynamic> jobs;
  final String? selectedJobId;
  final String? selectedLabelFallback;
  final ValueChanged<String?> onJobSelected;
  final InputDecoration decoration;
  final String noneOptionLabel;

  const JobSearchField({
    super.key,
    required this.jobs,
    required this.selectedJobId,
    required this.onJobSelected,
    required this.decoration,
    this.selectedLabelFallback,
    this.noneOptionLabel = '— None —',
  });

  static String jobNumberOf(dynamic job) {
    final data = job.data as Map<String, dynamic>? ?? {};
    final jn = '${data['job_number'] ?? ''}'.trim();
    if (jn.isNotEmpty) return jn;
    return job.id.toString();
  }

  static String? customerNameOf(dynamic job) {
    try {
      final expand = job.expand;
      if (expand != null && expand['customer'] != null) {
        final raw = expand['customer'];
        final first = raw is List
            ? (raw.isNotEmpty ? raw.first : null)
            : raw;
        if (first != null) {
          Map<String, dynamic>? cData;
          try {
            cData = first.data as Map<String, dynamic>?;
          } catch (_) {
            if (first is Map<String, dynamic>) cData = first;
          }
          if (cData != null) {
            final company = '${cData['company'] ?? ''}'.trim();
            if (company.isNotEmpty) return company;
            final name =
                '${cData['name'] ?? cData['company_name'] ?? ''}'.trim();
            if (name.isNotEmpty) return name;
          }
        }
      }
    } catch (_) {}
    final data = job.data as Map<String, dynamic>? ?? {};
    final snap = '${data['customer_name'] ?? ''}'.trim();
    return snap.isEmpty ? null : snap;
  }

  /// "job number - customer" when a customer is known; otherwise job number.
  static String labelFor(dynamic job) {
    final jn = jobNumberOf(job);
    final customer = customerNameOf(job);
    if (customer == null || customer.isEmpty) return jn;
    return '$jn - $customer';
  }

  /// MMDDYYYY job numbers → chronological key (same idea as Jobs screen).
  static int jobNumberSortKey(String? jobNumber) {
    final s = (jobNumber ?? '').replaceAll(RegExp(r'\D'), '');
    final eight = s.length >= 8 ? s.substring(0, 8) : s;
    if (eight.length != 8) return 0;
    final mm = int.tryParse(eight.substring(0, 2)) ?? 0;
    final dd = int.tryParse(eight.substring(2, 4)) ?? 0;
    final yyyy = int.tryParse(eight.substring(4, 8)) ?? 0;
    if (yyyy < 1990 || mm < 1 || mm > 12 || dd < 1 || dd > 31) return 0;
    return DateTime(yyyy, mm, dd).millisecondsSinceEpoch;
  }

  static List<dynamic> sortedByJobDateDesc(List<dynamic> source) {
    final copy = List<dynamic>.from(source);
    copy.sort((a, b) {
      final ka = jobNumberSortKey(jobNumberOf(a));
      final kb = jobNumberSortKey(jobNumberOf(b));
      if (ka != kb) return kb.compareTo(ka);
      return labelFor(b).compareTo(labelFor(a));
    });
    return copy;
  }

  String _displayForSelected() {
    if (selectedJobId == null) return '';
    for (final j in jobs) {
      if (j.id == selectedJobId) return labelFor(j);
    }
    return selectedLabelFallback ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final sorted = sortedByJobDateDesc(jobs);
    return Autocomplete<_JobOption>(
      key: ValueKey('job_search_$selectedJobId'),
      initialValue: TextEditingValue(text: _displayForSelected()),
      optionsBuilder: (textEditingValue) {
        final query = textEditingValue.text.trim().toLowerCase();
        final Iterable<dynamic> matches = query.isEmpty
            ? sorted
            : sorted.where((j) => labelFor(j).toLowerCase().contains(query));
        return [
          _JobOption.none(noneOptionLabel),
          ...matches.map(_JobOption.job),
        ];
      },
      displayStringForOption: (opt) => opt.display,
      onSelected: (opt) {
        if (opt.isNone) {
          onJobSelected(null);
        } else {
          onJobSelected(opt.job!.id as String);
        }
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        final hasLabel = (decoration.labelText ?? '').trim().isNotEmpty;
        return TextField(
          controller: controller,
          focusNode: focusNode,
          style: const TextStyle(fontSize: 14),
          decoration: decoration.copyWith(
            // Don't replace a floating label with a hint — empty fields
            // would lose the in-border title.
            hintText: hasLabel ? null : 'Search jobs…',
            floatingLabelBehavior: hasLabel
                ? FloatingLabelBehavior.always
                : decoration.floatingLabelBehavior,
            suffixIcon: const Icon(Icons.search, size: 20),
          ),
          onSubmitted: (_) => onFieldSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260, minWidth: 220),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final opt = options.elementAt(index);
                  return ListTile(
                    dense: true,
                    title: Text(opt.display, style: const TextStyle(fontSize: 14)),
                    onTap: () => onSelected(opt),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _JobOption {
  final String display;
  final dynamic job;
  final bool isNone;

  const _JobOption._({
    required this.display,
    this.job,
    this.isNone = false,
  });

  factory _JobOption.none(String label) =>
      _JobOption._(display: label, isNone: true);

  factory _JobOption.job(dynamic j) =>
      _JobOption._(display: JobSearchField.labelFor(j), job: j);
}
