import 'package:flutter/material.dart';

/// Type-to-search customer picker (PocketBase `customers` records).
class CustomerSearchField extends StatelessWidget {
  final List<dynamic> customers;
  final String? selectedCustomerId;
  final String? selectedLabelFallback;
  final ValueChanged<String?> onCustomerSelected;
  final InputDecoration decoration;
  final String noneOptionLabel;

  /// Visible rows in the popup before scrolling (~5 names).
  static const int visibleOptions = 5;
  static const double _optionExtent = 48;

  const CustomerSearchField({
    super.key,
    required this.customers,
    required this.selectedCustomerId,
    required this.onCustomerSelected,
    required this.decoration,
    this.selectedLabelFallback,
    this.noneOptionLabel = '— Select —',
  });

  static String labelFor(dynamic customer) {
    final data = customer.data as Map<String, dynamic>? ?? {};
    final name = '${data['company'] ?? data['name'] ?? ''}'.trim();
    if (name.isNotEmpty) return name;
    return customer.id.toString();
  }

  static List<dynamic> sortedByName(List<dynamic> source) {
    final copy = List<dynamic>.from(source);
    copy.sort((a, b) =>
        labelFor(a).toLowerCase().compareTo(labelFor(b).toLowerCase()));
    return copy;
  }

  String _displayForSelected() {
    if (selectedCustomerId == null) return '';
    for (final c in customers) {
      if (c.id == selectedCustomerId) return labelFor(c);
    }
    return selectedLabelFallback ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final sorted = sortedByName(customers);
    return Autocomplete<_CustomerOption>(
      key: ValueKey('customer_search_$selectedCustomerId'),
      initialValue: TextEditingValue(text: _displayForSelected()),
      optionsMaxHeight: visibleOptions * _optionExtent,
      optionsBuilder: (textEditingValue) {
        final query = textEditingValue.text.trim().toLowerCase();
        final Iterable<dynamic> matches = query.isEmpty
            ? sorted
            : sorted.where((c) => labelFor(c).toLowerCase().contains(query));
        return [
          _CustomerOption.none(noneOptionLabel),
          ...matches.map(_CustomerOption.customer),
        ];
      },
      displayStringForOption: (opt) => opt.display,
      onSelected: (opt) {
        if (opt.isNone) {
          onCustomerSelected(null);
        } else {
          onCustomerSelected(opt.customer!.id as String);
        }
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        final hasLabel = (decoration.labelText ?? '').trim().isNotEmpty;
        return TextField(
          controller: controller,
          focusNode: focusNode,
          style: const TextStyle(fontSize: 14),
          decoration: decoration.copyWith(
            hintText: hasLabel ? null : 'Search customers…',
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
              constraints: BoxConstraints(
                maxHeight: visibleOptions * _optionExtent,
                minWidth: 220,
              ),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemExtent: _optionExtent,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final opt = options.elementAt(index);
                  return ListTile(
                    dense: true,
                    title: Text(
                      opt.display,
                      style: const TextStyle(fontSize: 14),
                      overflow: TextOverflow.ellipsis,
                    ),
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

class _CustomerOption {
  final String display;
  final dynamic customer;
  final bool isNone;

  const _CustomerOption._({
    required this.display,
    this.customer,
    this.isNone = false,
  });

  factory _CustomerOption.none(String label) =>
      _CustomerOption._(display: label, isNone: true);

  factory _CustomerOption.customer(dynamic c) =>
      _CustomerOption._(display: CustomerSearchField.labelFor(c), customer: c);
}
