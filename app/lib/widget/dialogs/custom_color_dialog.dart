import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:refena_flutter/addons.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

const _beamSwatches = <Color>[
  Color(0xFF2563EB),
  Color(0xFF0EA5E9),
  Color(0xFF0D9488),
  Color(0xFF16A34A),
  Color(0xFFD97706),
  Color(0xFFEA580C),
  Color(0xFFE11D48),
  Color(0xFF7C3AED),
  Color(0xFF4F46E5),
  Color(0xFF334155),
];

/// Lightweight accent color picker with preset swatches and HEX input.
class CustomColorDialog extends StatefulWidget {
  final Color initialColor;

  const CustomColorDialog({required this.initialColor});

  @override
  State<CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<CustomColorDialog> {
  late Color _color = widget.initialColor;
  late final TextEditingController _hexController = TextEditingController(
    text: _toHex(widget.initialColor),
  );

  static String _toHex(Color c) => c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase();

  void _selectColor(Color c) {
    setState(() {
      _color = c;
      _hexController.text = _toHex(c);
    });
  }

  void _onHexChanged(String value) {
    final cleaned = value.trim().replaceAll('#', '');
    if (cleaned.length == 6) {
      final parsed = int.tryParse(cleaned, radix: 16);
      if (parsed != null) {
        setState(() => _color = Color(0xFF000000 | parsed));
      }
    }
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(t.settingsTab.general.colorOptions.custom),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _beamSwatches.map((swatch) {
              final selected = swatch.toARGB32() == _color.toARGB32();
              return InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => _selectColor(swatch),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: swatch,
                    shape: BoxShape.circle,
                    border: selected ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 2.5) : null,
                  ),
                  child: selected ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _hexController,
            maxLength: 7,
            onChanged: _onHexChanged,
            decoration: InputDecoration(
              prefixText: '#',
              counterText: '',
              labelText: 'HEX',
              suffixIcon: Padding(
                padding: const EdgeInsets.all(10),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: _color, shape: BoxShape.circle),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => context.pop(),
          child: Text(t.general.cancel),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.primary,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
          ),
          onPressed: () => context.global.dispatch(NavigateAction.pop(_color)),
          child: Text(t.general.confirm),
        ),
      ],
    );
  }
}
