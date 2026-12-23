import 'package:material_ui/material_ui.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:provider/provider.dart';
import 'package:updatium/providers/settings_provider.dart';

extension MaterialUiThemedM3EButton on M3EButton {
  M3EButton withMaterialUiTheme(BuildContext context) {
    final tactileFeedbackEnabled =
        Provider.of<SettingsProvider?>(
          context,
          listen: false,
        )?.tactileFeedbackEnabled ??
        true;
    final buttonDecoration = tactileFeedbackEnabled
        ? decoration
        : (decoration ?? const M3EButtonDecoration()).copyWith(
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
      decoration: buttonDecoration,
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
