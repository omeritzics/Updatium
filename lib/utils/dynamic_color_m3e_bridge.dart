import 'package:material_ui/material_ui.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:provider/provider.dart';
import 'package:updatium/providers/settings_provider.dart';

M3EButtonDecoration _buttonDecoration(
  BuildContext context,
  M3EButtonStyle style,
  M3EButtonDecoration? decoration,
) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final isTransparent =
      style == M3EButtonStyle.outlined || style == M3EButtonStyle.text;
  final (backgroundColor, foregroundColor) = switch (style) {
    M3EButtonStyle.filled => (scheme.primary, scheme.onPrimary),
    M3EButtonStyle.tonal => (
      scheme.secondaryContainer,
      scheme.onSecondaryContainer,
    ),
    M3EButtonStyle.outlined => (Colors.transparent, scheme.primary),
    M3EButtonStyle.elevated => (scheme.surfaceContainerLow, scheme.primary),
    M3EButtonStyle.text => (Colors.transparent, scheme.primary),
  };
  final defaults = M3EButtonDecoration.styleFrom(
    backgroundColor: backgroundColor,
    foregroundColor: foregroundColor,
    disabledBackgroundColor: isTransparent
        ? Colors.transparent
        : scheme.onSurface.withValues(alpha: 0.12),
    disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
    overlayColor: scheme.primary.withValues(alpha: 0.12),
    textStyle: theme.textTheme.labelLarge,
  );
  final defaultSide = style == M3EButtonStyle.outlined
      ? WidgetStateProperty.resolveWith<BorderSide?>(
          (states) => BorderSide(
            color: states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.12)
                : scheme.outline,
          ),
        )
      : null;
  if (decoration == null) return defaults.copyWith(side: defaultSide);

  return decoration.copyWith(
    backgroundColor: decoration.backgroundColor ?? defaults.backgroundColor,
    foregroundColor: decoration.foregroundColor ?? defaults.foregroundColor,
    side: decoration.side ?? defaultSide,
    overlayColor: decoration.overlayColor ?? defaults.overlayColor,
    textStyle: decoration.textStyle ?? defaults.textStyle,
  );
}

extension MaterialUiThemedM3EButton on M3EButton {
  M3EButton withMaterialUiTheme(BuildContext context) {
    final tactileFeedbackEnabled =
        Provider.of<SettingsProvider?>(
          context,
          listen: false,
        )?.tactileFeedbackEnabled ??
        true;
    final buttonDecoration = _buttonDecoration(context, style, decoration);
    final feedbackDecoration = tactileFeedbackEnabled
        ? buttonDecoration
        : buttonDecoration.copyWith(
            enableFeedback: false,
            haptic: M3EHapticFeedback.none,
          );

    return M3EButton(
      key: key,
      onPressed: onPressed,
      style: style,
      size: size,
      shape: shape,
      enabled: enabled,
      statesController: statesController,
      decoration: feedbackDecoration,
      focusNode: focusNode,
      autofocus: autofocus,
      onFocusChange: onFocusChange,
      semanticLabel: semanticLabel,
      tooltip: tooltip,
      mouseCursor: mouseCursor,
      onLongPress: onLongPress,
      onHover: onHover,
      enableFeedback: tactileFeedbackEnabled && enableFeedback,
      splashFactory: splashFactory,
      child: child,
    );
  }
}

M3EFloatingToolbarDecoration m3eToolbarDecoration(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return M3EFloatingToolbarDecoration(
    colors: M3EFloatingToolbarColors(
      toolbarContainerColor: scheme.surfaceContainer,
      toolbarContentColor: scheme.onSurface,
      fabContainerColor: scheme.primaryContainer,
      fabContentColor: scheme.onPrimaryContainer,
    ),
  );
}
