import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme.dart';

/// Vertically scrolling body used by the display-settings overlay.
class PanelScrollBody extends StatelessWidget {
  const PanelScrollBody({
    super.key,
    required this.children,
    this.scrollKey,
    this.padding = const EdgeInsets.fromLTRB(18, 2, 18, 20),
  });

  final List<Widget> children;
  final Key? scrollKey;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: scrollKey,
      padding: padding,
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

/// Small uppercase-ish section label used to group controls.
class PanelSection extends StatelessWidget {
  const PanelSection({
    super.key,
    required this.title,
    required this.children,
    this.topGap = 16,
    this.bottomGap = 8,
  });

  final String title;
  final List<Widget> children;
  final double topGap;
  final double bottomGap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: topGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.only(left: 2, bottom: bottomGap),
            child: Text(title, style: PtText.section),
          ),
          ...children,
        ],
      ),
    );
  }
}

/// Subtle explanatory note with an info glyph.
class PanelNote extends StatelessWidget {
  const PanelNote({
    super.key,
    required this.text,
    this.icon = Icons.info_outline_rounded,
  });

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(icon, size: 14, color: PtColors.faint),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
                height: 1.45,
                color: PtColors.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Selectable pill (single-choice groups such as 着色方式 / 色带 / 背景).
class PtChoiceChip extends StatelessWidget {
  const PtChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.leading,
    this.showCheck = true,
    this.semanticLabel,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? leading;
  final bool showCheck;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = selected ? PtColors.accent : PtColors.textSoft;
    final chip = Material(
      color: selected ? const Color(0xFF183A3D) : const Color(0xFF12222F),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PtRadii.chip),
        side: BorderSide(
          color: selected ? const Color(0xFF2E6B66) : PtColors.border,
          width: selected ? 1.2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (selected && showCheck) ...<Widget>[
                const Icon(
                  Icons.check_rounded,
                  size: 15,
                  color: PtColors.accent,
                ),
                const SizedBox(width: 4),
              ],
              if (leading != null) ...<Widget>[
                leading!,
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PtText.chip.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: semanticLabel ?? label,
      child: ExcludeSemantics(
        child: Opacity(opacity: enabled ? 1 : 0.38, child: chip),
      ),
    );
  }
}

/// One option of [PtSegmented].
class PtSegmentOption<T> {
  const PtSegmentOption({required this.value, required this.label, this.key});

  final T value;
  final String label;
  final Key? key;
}

/// Equal-width segmented control (2–4 options).
class PtSegmented<T> extends StatelessWidget {
  const PtSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.enabled = true,
  });

  final List<PtSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.42,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: const Color(0xFF0A151F),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: PtColors.border),
        ),
        child: Row(
          children: <Widget>[
            for (final option in options)
              Expanded(
                child: _SegmentButton<T>(
                  option: option,
                  selected: option.value == selected,
                  onTap: enabled ? () => onSelected(option.value) : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton<T> extends StatelessWidget {
  const _SegmentButton({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final PtSegmentOption<T> option;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: option.label,
      child: ExcludeSemantics(
        child: Material(
          color: selected ? const Color(0xFF1C3D3F) : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: option.key,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Center(
                child: Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PtText.chip.copyWith(
                    color: selected ? PtColors.accent : PtColors.muted,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Label + switch row; the whole row is the tap target.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final canToggle = enabled && onChanged != null;
    final sub = subtitle?.trim() ?? '';
    return Semantics(
      container: true,
      toggled: value,
      enabled: canToggle,
      label: sub.isEmpty ? title : '$title，$sub',
      child: ExcludeSemantics(
        child: InkWell(
          onTap: canToggle ? () => onChanged!(!value) : null,
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          title,
                          style: PtText.body.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: canToggle ? PtColors.text : PtColors.faint,
                          ),
                        ),
                        if (sub.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            sub,
                            style: const TextStyle(
                              fontSize: 11.5,
                              height: 1.35,
                              color: PtColors.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(value: value, onChanged: canToggle ? onChanged : null),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Label + value label + Material slider, with optional debounced handlers.
class SliderRow extends StatelessWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    this.onChanged,
    this.onChangeEnd,
    this.sliderKey,
    this.enabled = true,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final Key? sliderKey;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final active = enabled && onChanged != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  style: PtText.body.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: active ? PtColors.text : PtColors.faint,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                valueLabel,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: PtColors.accent,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        SliderTheme(
          data: Theme.of(context).sliderTheme.copyWith(
            trackHeight: 4,
            disabledActiveTrackColor: PtColors.accentDeep,
            disabledInactiveTrackColor: PtColors.border,
          ),
          child: Slider(
            key: sliderKey,
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: active ? onChanged : null,
            onChangeEnd: active ? onChangeEnd : null,
            semanticFormatterCallback: (_) => valueLabel,
          ),
        ),
      ],
    );
  }
}

/// Labelled text field with a consistent dark look and inline error text.
class PtTextField extends StatelessWidget {
  const PtTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.fieldKey,
    this.errorText,
    this.helperText,
    this.enabled = true,
    this.keyboardType,
    this.textInputAction = TextInputAction.done,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.maxLength,
    this.prefixIcon,
    this.suffixText,
    this.inputFormatters,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final Key? fieldKey;
  final String? errorText;
  final String? helperText;
  final bool enabled;
  final TextInputType? keyboardType;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final int? maxLength;
  final IconData? prefixIcon;
  final String? suffixText;
  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: PtColors.muted,
            ),
          ),
        ),
        TextField(
          key: fieldKey,
          controller: controller,
          enabled: enabled,
          keyboardType: keyboardType,
          textInputAction: textInputAction,
          autocorrect: false,
          enableSuggestions:
              keyboardType == TextInputType.text || keyboardType == null,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          autofocus: autofocus,
          maxLength: maxLength,
          inputFormatters: inputFormatters,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: PtColors.text,
            height: 1.3,
          ),
          decoration: InputDecoration(
            hintText: hint,
            errorText: errorText,
            helperText: helperText,
            helperMaxLines: 3,
            counterText: '',
            prefixIcon: prefixIcon == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(left: 12, right: 8),
                    child: Icon(prefixIcon, size: 18, color: PtColors.muted),
                  ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 0,
              minHeight: 0,
            ),
            suffixText: suffixText,
            suffixStyle: const TextStyle(
              fontSize: 12.5,
              color: PtColors.muted,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

/// Small gradient strip used as the leading swatch for palette chips.
class PaletteSwatch extends StatelessWidget {
  const PaletteSwatch({super.key, required this.colors, this.width = 30});

  final List<int> colors;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: 8,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        gradient: LinearGradient(
          colors: <Color>[for (final c in colors) Color(c)],
        ),
      ),
    );
  }
}
