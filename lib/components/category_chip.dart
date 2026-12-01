// ignore: deprecated_member_use
import 'package:material_ui/material_ui.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:updatium/utils/dynamic_color_m3e_bridge.dart';
import 'package:updatium/services/slang_converter.dart';

/// Reusable category chip widget for consistent category selection display
class CategoryChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color categoryColor;
  final ValueChanged<bool>? onSelected;
  final bool showCheckmark;

  const CategoryChip({
    super.key,
    required this.label,
    required this.selected,
    required this.categoryColor,
    this.onSelected,
    this.showCheckmark = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final onSelectedColor = colorScheme.onPrimary;
    final onUnselectedColor = colorScheme.onSurface;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: selected ? onSelectedColor : onUnselectedColor,
          fontWeight: selected ? FontWeight.bold : null,
        ),
      ),
      selected: selected,
      backgroundColor: categoryColor.withValues(alpha: 0.3),
      selectedColor: categoryColor,
      side: BorderSide(color: categoryColor, width: 1),
      visualDensity: VisualDensity.compact,
      showCheckmark: showCheckmark,
      checkmarkColor: onSelectedColor,
      onSelected: onSelected,
    );
  }
}

class CategoryEditorDialog extends StatefulWidget {
  final String? initialName;
  final Color? initialColor;
  final String title;
  final String confirmButtonText;

  const CategoryEditorDialog({
    super.key,
    this.initialName,
    this.initialColor,
    required this.title,
    required this.confirmButtonText,
  });

  @override
  State<CategoryEditorDialog> createState() => _CategoryEditorDialogState();
}

class _CategoryEditorDialogState extends State<CategoryEditorDialog> {
  late TextEditingController _nameController;
  late Color _selectedColor;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName ?? '');
    _selectedColor =
        widget.initialColor ?? Theme.of(context).colorScheme.primary;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _showColorPicker() async {
    final Color colorBeforeDialog = _selectedColor;
    final result =
        await ColorPicker(
          color: _selectedColor,
          onColorChanged: (Color color) =>
              setState(() => _selectedColor = color),
          actionButtons: const ColorPickerActionButtons(
            okButton: true,
            closeButton: true,
            dialogActionButtons: false,
          ),
          pickersEnabled: const <ColorPickerType, bool>{
            ColorPickerType.both: false,
            ColorPickerType.primary: true,
            ColorPickerType.accent: false,
            ColorPickerType.bw: false,
            ColorPickerType.custom: true,
            ColorPickerType.wheel: true,
          },
          pickerTypeLabels: <ColorPickerType, String>{
            ColorPickerType.custom: 'standard'.t(),
            ColorPickerType.wheel: 'custom'.t(),
          },
          wheelDiameter: 192,
          wheelSquareBorderRadius: 32,
          width: 48,
          height: 48,
          borderRadius: 24,
          spacing: 8,
          runSpacing: 8,
          enableShadesSelection: false,
          showMaterialName: false,
          showColorName: false,
          copyPasteBehavior: const ColorPickerCopyPasteBehavior(
            longPressMenu: true,
          ),
        ).showPickerDialog(
          context,
          transitionBuilder:
              (
                BuildContext context,
                Animation<double> a1,
                Animation<double> a2,
                Widget widget,
              ) {
                final curvedValue = Curves.easeInCubic.transform(a1.value);
                return Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.diagonal3Values(
                    curvedValue,
                    curvedValue,
                    1,
                  ),
                  child: Opacity(opacity: curvedValue, child: widget),
                );
              },
          transitionDuration: const Duration(milliseconds: 250),
        );

    if (!result) {
      setState(() => _selectedColor = colorBeforeDialog);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _nameController,
                autofocus: true,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                decoration: InputDecoration(
                  labelText: 'name'.t(),
                  border: const OutlineInputBorder(),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return '${'name'.t()} ${'requiredInBrackets'.t()}';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t('selectX', args: ['color'.t().toLowerCase()]),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: _showColorPicker,
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: _selectedColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outline,
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('cancel'.t()),
        ),
        M3EButton(
          style: M3EButtonStyle.filled,
          onPressed: () {
            if (_formKey.currentState?.validate() ?? false) {
              Navigator.pop(
                context,
                CategoryResult(
                  name: _nameController.text.trim(),
                  color: _selectedColor,
                ),
              );
            }
          },
          child: Text(widget.confirmButtonText),
        ).withMaterialUiTheme(context),
      ],
    );
  }
}

class CategoryResult {
  final String name;
  final Color color;

  CategoryResult({required this.name, required this.color});
}

Future<CategoryResult?> showCategoryEditorDialog(
  BuildContext context, {
  String? initialName,
  Color? initialColor,
  required String title,
  required String confirmButtonText,
}) {
  return showDialog<CategoryResult>(
    context: context,
    builder: (context) => CategoryEditorDialog(
      initialName: initialName,
      initialColor: initialColor,
      title: title,
      confirmButtonText: confirmButtonText,
    ),
  );
}
