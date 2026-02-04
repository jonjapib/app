// simple_ip_dialog.dart
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SimpleIpDialog extends StatefulWidget {
  const SimpleIpDialog({super.key});

  @override
  State<SimpleIpDialog> createState() => _SimpleIpDialogState();
}

class _SimpleIpDialogState extends State<SimpleIpDialog> {
  final TextEditingController _ipController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadCurrentIp();
  }

  Future<void> _loadCurrentIp() async {
    final prefs = await SharedPreferences.getInstance();
    final currentIp = prefs.getString('server_ip') ?? '192.168.100.11';
    _ipController.text = currentIp;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cambiar IP del servidor'),
      content: TextField(
        controller: _ipController,
        decoration: const InputDecoration(
          hintText: 'Nueva IP',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () async {
            if (_ipController.text.isNotEmpty) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('server_ip', _ipController.text.trim());
              Navigator.pop(context, _ipController.text.trim());
            }
          },
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}