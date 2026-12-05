import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../core/l10n/app_i18n.dart';

/// Unified minimalist 14px-radius borderless card search field (`AGENTS.md` §2).
class CompactSearchField extends StatefulWidget {
  const CompactSearchField({
    super.key,
    required this.hintText,
    required this.value,
    required this.onChanged,
    required this.onClear,
    this.autofocus = false,
  });

  final String hintText;
  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final bool autofocus;

  @override
  State<CompactSearchField> createState() => _CompactSearchFieldState();
}

class _CompactSearchFieldState extends State<CompactSearchField> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(covariant CompactSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _ctrl.text) {
      _ctrl.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: MifanSurfaceLevel.card.colorOf(scheme),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: TextField(
        controller: _ctrl,
        autofocus: widget.autofocus,
        onChanged: widget.onChanged,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 19,
            color: scheme.onSurfaceVariant,
          ),
          prefixIconConstraints:
              const BoxConstraints(minWidth: 42, minHeight: 38),
          hintText: widget.hintText,
          hintStyle: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          suffixIcon: widget.value.isNotEmpty
              ? IconButton(
                  tooltip: tr('Clear'),
                  icon: const Icon(Icons.close_rounded, size: 17),
                  onPressed: () {
                    _ctrl.clear();
                    widget.onClear();
                  },
                )
              : null,
        ),
      ),
    );
  }
}

/// Unified minimalist 12px-radius checkmark-free filter pill (`AGENTS.md` §2).
class CompactFilterPill extends StatelessWidget {
  const CompactFilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg =
        selected ? scheme.primary : MifanSurfaceLevel.card.colorOf(scheme);
    final fg = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
