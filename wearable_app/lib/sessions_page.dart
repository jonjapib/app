import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:wearable_app/helpers/global_state.dart';
import 'package:wearable_app/widgets/custom_header.dart';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';

class SessionsPage extends StatefulWidget {
  const SessionsPage({super.key});

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  final DatabaseReference _sessionsRef =
  FirebaseDatabase.instance.ref('conteos_sesion');
  late StreamSubscription<DatabaseEvent> _sessionsSubscription;

  List<Map<String, dynamic>> sessions = [];

  @override
  void initState() {
    super.initState();

    _sessionsSubscription = _sessionsRef.onValue.listen((event) {
      if (!mounted) return;

      final data = event.snapshot.value as Map<dynamic, dynamic>?;

      if (data != null) {
        final tempList = <Map<String, dynamic>>[];

        data.forEach((key, value) {
          final Map<dynamic, dynamic> sessionData =
              value as Map<dynamic, dynamic>? ?? {};

          final packetIDRaw = sessionData['packetID'];
          final packetIDOffRaw = sessionData['packetID_Off'];

          int packetID = 0;
          int packetIDOff = 0;

          if (packetIDRaw is int) {
            packetID = packetIDRaw;
          } else if (packetIDRaw is String) {
            packetID = int.tryParse(packetIDRaw) ?? 0;
          }

          if (packetIDOffRaw is int) {
            packetIDOff = packetIDOffRaw;
          } else if (packetIDOffRaw is String) {
            packetIDOff = int.tryParse(packetIDOffRaw) ?? 0;
          }

          final totalPaquetes = packetID + packetIDOff;
          final dispositivoId =
              sessionData['dispositivo_id']?.toString() ?? 'Desconocido';

          // Extraemos el timestamp (puede ser null)
          final timestampStr = sessionData['timestamp']?.toString();

          tempList.add({
            'name': key.toString(),
            'totalPaquetes': totalPaquetes,
            'dispositivo_id': dispositivoId,
            'timestamp': timestampStr,
          });
        });

        // Ordenar la lista por timestamp descendente (más reciente primero)
        tempList.sort((a, b) {
          final aTimestampStr = a['timestamp'] as String?;
          final bTimestampStr = b['timestamp'] as String?;

          if (aTimestampStr == null && bTimestampStr == null) return 0;
          if (aTimestampStr == null) return 1; // Sin timestamp al final
          if (bTimestampStr == null) return -1;

          final aDate = DateTime.tryParse(aTimestampStr);
          final bDate = DateTime.tryParse(bTimestampStr);

          if (aDate == null && bDate == null) return 0;
          if (aDate == null) return 1;
          if (bDate == null) return -1;

          return bDate.compareTo(aDate); // Orden descendente
        });

        setState(() {
          sessions = tempList;
        });
      } else {
        setState(() {
          sessions = [];
        });
      }
    });
  }

  @override
  void dispose() {
    _sessionsSubscription.cancel();
    super.dispose();
  }

  Future<void> _eliminarSesion(String name) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmar eliminación'),
        content: Text('¿Estás seguro que quieres eliminar la sesión "$name"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Eliminar', style: TextStyle(color: Color(0xFFF44336))),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await _sessionsRef.child(name).remove();

        // --- Quitar de la lista local inmediatamente ---
        if (mounted) {
          setState(() {
            sessions.removeWhere((s) => s['name'] == name);
          });

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Sesión "$name" eliminada')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error al eliminar: $e')),
          );
        }
      }
    }
  }

  Future<void> _guardarSesion(String sessionId, String dispositivoName) async {
    try {
      final state = GlobalState();
      final String? token = state.authToken;
      final int? usuarioId = state.usuarioId;

      if (token == null || sessionId.isEmpty || usuarioId == null) {
        throw Exception('Faltan datos para notificar la sesión');
      }

      // 1. Obtener o crear el dispositivo y obtener su ID
      int? dispositivoId = await _obtenerOCrearDispositivoPorNombre(dispositivoName, token);

      if (dispositivoId == null) {
        throw Exception('No se pudo obtener ni crear el dispositivo');
      }

      // 2. Crear payload con el ID obtenido
      final payload = {
        'sesion_nombre': sessionId,
        'usuario_id': usuarioId,
        'dispositivo_id': dispositivoId,
      };
      final prefs = await SharedPreferences.getInstance();
      final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';
      final url = Uri.parse(

        'http://$serverIp:8000/api/guardar_sesion_firebase/',
        //https://wearable-system-orv7.onrender.com
      );

      final headers = {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };

      final response = await http.post(
        url,
        headers: headers,
        body: jsonEncode(payload),
      );

      if (response.statusCode == 200 ||
          response.statusCode == 201 ||
          response.statusCode == 202) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Sesión "$sessionId" guardada en backend correctamente'),
            ),
          );
        }
      } else {
        throw Exception('Error en backend: ${response.statusCode} - ${response.body}');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al guardar sesión: $e')),
        );
      }
    }
  }

  Future<int?> _obtenerOCrearDispositivoPorNombre(String deviceName, String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';
      final url = Uri.parse(

        'http://$serverIp :8000/api/dispositivos/?nombre=$deviceName',
        //https://wearable-system-orv7.onrender.com

      );

      final headers = {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };

      final resp = await http.get(url, headers: headers);

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is List && data.isNotEmpty) {
          final dispositivoId = data[0]['id'];
          print('Dispositivo existente: $deviceName con ID: $dispositivoId');
          return dispositivoId;
        } else {
          final nuevoId = await _crearDispositivo(deviceName, token);
          print('Se creó un nuevo dispositivo: $deviceName con ID: $nuevoId');
          return nuevoId;
        }
      } else {
        throw Exception('Error buscando dispositivo: ${resp.statusCode}');
      }
    } catch (e) {
      print('Error en obtener o crear dispositivo: $e');
      return null;
    }
  }

  Future<int?> _crearDispositivo(String nombre, String token) async {
    final prefs = await SharedPreferences.getInstance();
    final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';
    final url = Uri.parse(
      'http://$serverIp:8000/api/dispositivos/',
        //https://wearable-system-orv7.onrender.com

    );

    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };

    final body = jsonEncode({'nombre': nombre});
    final response = await http.post(url, headers: headers, body: body);

    if (response.statusCode == 201) {
      final data = jsonDecode(response.body);
      return data['id'];
    } else {
      print('Error creando dispositivo: ${response.statusCode} - ${response.body}');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final orientation = MediaQuery.of(context).orientation;
    final bool isPortrait = orientation == Orientation.portrait;

    final iconButtonWidth = 48.0;
    const double verticalSubtitleFontSize = 16.0;

    final titleFontSize = screenWidth * 0.06;
    final subtitleFontSize =
    isPortrait ? verticalSubtitleFontSize : screenWidth * 0.03;
    final textFontSize = 14.0;

    return Scaffold(
      body: Column(
        children: [
          CustomHeader(
            title: 'Sesiones guardadas',
            onBack: () => Navigator.pop(context),
          ),
          Expanded(
            child: sessions.isEmpty
                ? Center(
              child: Text(
                'No hay sesiones guardadas.',
                style: TextStyle(fontSize: textFontSize),
              ),
            )
                : Padding(
              padding: EdgeInsets.symmetric(
                horizontal: screenWidth * 0.03,
                vertical: screenHeight * 0.01,
              ),
              child: ListView.separated(
                itemCount: sessions.length,
                separatorBuilder: (_, __) => const Divider(),
                itemBuilder: (context, index) {
                  final session = sessions[index];
                  final name = session['name'] as String;
                  final totalPaquetes = session['totalPaquetes'] as int;
                  final dispositivoId = session['dispositivo_id'] as String;
                  final timestamp = session['timestamp'] as String?;
                  String timestampText = '';
                  if (timestamp != null) {
                    timestampText = 'Timestamp: $timestamp\n';
                  }

                  return ListTile(
                    title: Text(
                      name,
                      style: TextStyle(
                        fontSize: titleFontSize * 0.6,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      'Total paquetes: $totalPaquetes\nDispositivo: $dispositivoId\n$timestampText',
                      style: TextStyle(fontSize: subtitleFontSize),
                    ),
                    trailing: SizedBox(
                      width: iconButtonWidth * 2.2,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.delete,
                                color: Color(0xFFF44336)),
                            tooltip: 'Eliminar',
                            onPressed: () => _eliminarSesion(name),
                          ),
                          IconButton(
                            icon: const Icon(Icons.cloud_upload,
                                color: Color(0xFF002649)),
                            tooltip: 'Guardar',
                            onPressed: () => _guardarSesion(name, dispositivoId),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
