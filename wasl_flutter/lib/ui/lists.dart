// Grouped lists, rows, switches and segmented controls.
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../state/app_state.dart';
import '../theme.dart';
import 'kit.dart';

class Group extends StatelessWidget {
  const Group({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    return Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++)
            DecoratedBox(
              decoration: i == 0
                  ? const BoxDecoration()
                  : const BoxDecoration(
                      border: Border(top: BorderSide(color: AppColors.hairline)),
                    ),
              child: children[i],
            ),
        ],
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final rtl = context.app.isRTL;
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
      child: T(
        rtl ? text : text.toUpperCase(),
        weight: 'bold',
        size: 11.5,
        color: AppColors.textFaint,
        style: TextStyle(letterSpacing: rtl ? 0 : 1.4),
        textAlign: rtl ? TextAlign.right : TextAlign.left,
      ),
    );
  }
}

const _tones = {
  'green': (Color(0xFF7FD3AE), Color.fromRGBO(43, 138, 103, 0.18)),
  'warm': (Color(0xFFE8957F), Color.fromRGBO(200, 85, 61, 0.16)),
  'gold': (Color(0xFFE3B04B), Color.fromRGBO(227, 176, 75, 0.14)),
};

class ListRow extends StatefulWidget {
  const ListRow({
    super.key,
    this.icon,
    this.lead,
    this.tone = 'green',
    required this.title,
    this.sub,
    this.onTap,
    this.right,
    this.chevron = true,
    this.semanticsLabel,
    this.progress,
  });
  final IconData? icon;
  final String? lead;
  final String tone;
  final String title;
  final String? sub;
  final VoidCallback? onTap;
  final Widget? right;
  final bool chevron;
  final String? semanticsLabel;
  final double? progress;
  @override
  State<ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<ListRow> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final rtl = context.app.isRTL;
    final (fg, bg) = _tones[widget.tone] ?? _tones['green']!;
    final align = rtl ? TextAlign.right : TextAlign.left;
    return Semantics(
      button: widget.onTap != null,
      label: widget.semanticsLabel ?? widget.title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap != null ? (_) => setState(() => _down = true) : null,
        onTapUp: widget.onTap != null ? (_) => setState(() => _down = false) : null,
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap == null
            ? null
            : () {
                tap();
                widget.onTap!();
              },
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          color: _down ? AppColors.glassFill : Colors.transparent,
          child: Row(
            spacing: 12,
            children: [
              if (widget.icon != null || widget.lead != null)
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: fg.withValues(alpha: 0.133)),
                  ),
                  child: widget.icon != null ? Icon(widget.icon, size: 19, color: fg) : T(widget.lead!, weight: 'bold', size: 14, color: fg),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    T(widget.title, weight: 'semibold', size: 15, textAlign: align),
                    if (widget.sub != null && widget.sub!.isNotEmpty) T(widget.sub!, size: 12.5, color: AppColors.textMuted, maxLines: 2, textAlign: align),
                    if (widget.progress != null)
                      Container(
                        height: 4,
                        margin: const EdgeInsets.only(top: 7),
                        decoration: BoxDecoration(color: const Color.fromRGBO(243, 237, 225, 0.1), borderRadius: BorderRadius.circular(2)),
                        clipBehavior: Clip.antiAlias,
                        alignment: AlignmentDirectional.centerStart,
                        child: FractionallySizedBox(
                          widthFactor: widget.progress!.clamp(0.0, 1.0).toDouble(),
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [AppColors.primary, AppColors.primaryText]),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.right != null) widget.right!,
              if (widget.onTap != null && widget.chevron) Flip(child: Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textFaint)),
            ],
          ),
        ),
      ),
    );
  }
}

class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.title, this.sub, required this.value, required this.onChange});
  final String title;
  final String? sub;
  final bool value;
  final ValueChanged<bool> onChange;
  @override
  Widget build(BuildContext context) {
    final rtl = context.app.isRTL;
    final align = rtl ? TextAlign.right : TextAlign.left;
    return Semantics(
      toggled: value,
      label: title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          tap();
          onChange(!value);
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    T(title, weight: 'semibold', size: 15, textAlign: align),
                    if (sub != null) T(sub!, size: 12.5, color: AppColors.textMuted, textAlign: align),
                  ],
                ),
              ),
              ExcludeSemantics(
                child: Switch(
                  value: value,
                  onChanged: onChange,
                  activeTrackColor: AppColors.primary,
                  activeThumbColor: const Color(0xFFF3EDE1),
                  inactiveTrackColor: AppColors.surfaceAlt,
                  inactiveThumbColor: AppColors.textMuted,
                  trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// options: (value, label, icon?)
class Segmented<V> extends StatelessWidget {
  const Segmented({super.key, required this.options, required this.value, required this.onChange, this.label});
  final List<(V, String, IconData?)> options;
  final V? value;
  final ValueChanged<V> onChange;
  final String? label;
  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: const Color.fromRGBO(18, 21, 19, 0.6),
          borderRadius: BorderRadius.circular(Radii.pill),
          border: Border.all(color: AppColors.hairline),
        ),
        child: Row(
          spacing: 3,
          children: [
            for (final o in options)
              Expanded(
                child: Semantics(
                  selected: o.$1 == value,
                  inMutuallyExclusiveGroup: true,
                  button: true,
                  label: o.$2,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      tap();
                      onChange(o.$1);
                    },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 40),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: o.$1 == value
                          ? BoxDecoration(
                              color: AppColors.surfaceAlt,
                              borderRadius: BorderRadius.circular(Radii.pill),
                              border: Border.all(color: const Color.fromRGBO(127, 211, 174, 0.26)),
                            )
                          : null,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 6,
                        children: [
                          if (o.$3 != null) Icon(o.$3, size: 17, color: o.$1 == value ? AppColors.primaryText : AppColors.textMuted),
                          if (o.$2.isNotEmpty)
                            Flexible(
                              child: T(o.$2, weight: 'semibold', size: 13.5, color: o.$1 == value ? AppColors.text : AppColors.textMuted, maxLines: 1),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.controller, this.onChanged, required this.placeholder});
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;
  final String placeholder;
  @override
  Widget build(BuildContext context) {
    final rtl = context.app.isRTL;
    return Glass(
      radius: Radii.pill,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        spacing: 10,
        children: [
          Icon(LucideIcons.search, size: 18, color: AppColors.textFaint),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              textAlign: rtl ? TextAlign.right : TextAlign.left,
              style: TextStyle(fontFamily: Fonts.sans, fontWeight: FontWeight.w500, fontSize: 15, color: AppColors.text),
              cursorColor: AppColors.primaryText,
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                hintText: placeholder,
                hintStyle: TextStyle(fontFamily: Fonts.sans, fontWeight: FontWeight.w500, fontSize: 15, color: AppColors.textFaint),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
