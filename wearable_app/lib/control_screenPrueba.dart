import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:wearable_app/helpers/global_state.dart';


class ControlScreen extends StatefulWidget {
  final BluetoothDevice device;
  const ControlScreen({super.key, required this.device});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  final DatabaseReference databaseRef = FirebaseDatabase.instance.ref();
  late BluetoothDevice device;
  int batteryLevelDisplay = 0;
  int memoryUsageDisplay = 0;
  int rssiDisplay = 0;
  Timer? rssiTimer;

  StreamSubscription? dataSubscription;
  StreamSubscription<BluetoothConnectionState>? connectionSubscription;
  StreamSubscription<ConnectivityResult>? connectivitySubscription;

  List<String> sessionData = [];
  List<Map<String, dynamic>> paquetesPendientes = [];

  bool isMeasuring = false;
  int sessionCount = 0;
  int packetID = 0;
  int lastPacketIdFromWearable = -1;
  int packetCycleCount = 0;
  double separationDistance = 0.0;
  bool hasInternet = true;

  BluetoothCharacteristic? ppgCharacteristic;

  DatabaseReference? currentInternetDisconnectionRef;

  late String sessionId;

  //Esta es para probar nrF
  final String ppgServiceUuid = "12345678-1234-5678-1234-56789abcdef0";
  final String ppgCharUuid = "6aa5000a-6352-4d57-a7b4-003a416fbb0b";


  @override
  void initState() {
    super.initState();
    device = widget.device;
    obtenerCrearDispositivo();
    isMeasuring = true;
  }

  @override
  void dispose() {
    dataSubscription?.cancel();
    connectionSubscription?.cancel();
    connectivitySubscription?.cancel();
    device.disconnect();
    super.dispose();
  }

  void obtenerCrearDispositivo() async {
    final token = GlobalState().authToken ?? '';
    final deviceName = device.name;
    final state = GlobalState();

    try {
      //final url = Uri.parse('https://wearable-system-deploy.onrender.com/api/dispositivos/?nombre=$deviceName');
      final url = Uri.parse('http://192.168.100.11:8000/api/dispositivos/?nombre=$deviceName');
      final headers = {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };
      final resp = await http.get(url, headers: headers);

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is List && data.isNotEmpty) {
          state.dispositivoId = data[0]['id'];
          print('Dispositivo existente: $deviceName con ID: ${state.dispositivoId}');
        } else {
          final nuevoId = await crearDispositivo(deviceName, token);
          state.dispositivoId = nuevoId;
          print('Se creó un nuevo dispositivo: $deviceName con ID: $nuevoId');
        }
      } else {
        throw Exception('Error buscando dispositivo');
      }
    } catch (e) {
      print('Error en obtener o crear dispositivo: $e');
    }
  }

  Future<int?> crearDispositivo(String nombre, String token) async {
    //final url = Uri.parse('https://wearable-system-deploy.onrender.com/api/dispositivos/');
    final url = Uri.parse('http://192.168.100.11:8000/api/dispositivos/');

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
      throw Exception('Error creando dispositivo: ${response.statusCode}');
    }
  }

  void listenInternetConnectivity(String sessionId) {
    connectivitySubscription = Connectivity().onConnectivityChanged.listen((
        ConnectivityResult result,
        ) async {
      final dbBase = databaseRef.child(
        "sesiones_pruebas/$sessionId/desconexiones",
      );

      if (result == ConnectivityResult.none) {
        hasInternet = false;
        currentInternetDisconnectionRef = dbBase.push();
        await currentInternetDisconnectionRef!.set({
          "timestamp": DateTime.now().toUtc().toIso8601String(),
          "tipo": "internet",
          "evento": "desconexion",
        });
      } else {
        if (currentInternetDisconnectionRef != null) {
          hasInternet = true;
          await currentInternetDisconnectionRef!.set({
            "timestamp": DateTime.now().toUtc().toIso8601String(),
            "tipo": "internet",
            "evento": "reconexion",
          });
          currentInternetDisconnectionRef = null;
          await enviarPaquetesPendientes();
        }
      }
    });
  }

  Future<void> enviarPaquetesPendientes() async {
    if (!hasInternet) return;

    List<Map<String, dynamic>> enviados = [];
    for (var paquete in paquetesPendientes) {
      try {
        await databaseRef
            .child(
          "sesiones_pruebas/${paquete['session_id']}/paquetes/${paquete['packet_id_app']}",
        )
            .set(paquete);
        enviados.add(paquete);
      } catch (e) {
        print('Error enviando paquete pendiente: $e');
        break;
      }
    }
    paquetesPendientes.removeWhere((p) => enviados.contains(p));
  }

  Future<void> startMeasurement() async {
    if (isMeasuring) return;

    separationDistance = 0.0;

    try {
      final services = await device.discoverServices();
      final ppgService = services.firstWhere(
            (s) => s.uuid.toString().toLowerCase() == ppgServiceUuid,
        orElse: () => throw Exception("Servicio PPG no encontrado"),
      );
      ppgCharacteristic = ppgService.characteristics.firstWhere(
            (c) => c.uuid.toString().toLowerCase() == ppgCharUuid,
        orElse: () => throw Exception("Característica PPG no encontrada"),
      );

      //Inicialización de sesión
      sessionCount++;
      sessionData.clear();
      lastPacketIdFromWearable = -1;
      packetCycleCount = 0;
      packetID = 0;
      sessionData.add("SesionMedicion $sessionCount");
      sessionData.add("packetID_app,timestamp_app,raw_data,rssi");

      sessionId = "session_${DateTime.now().millisecondsSinceEpoch}_$sessionCount";
      final state = GlobalState();
      state.sesionId = sessionId;

      await databaseRef.child("sesion_activa").set(sessionId);
      await databaseRef.child("dispositivo_activo").set(device.name);

      _startRssiTimer();

      connectionSubscription = device.connectionState.listen((BluetoothConnectionState state) async {
        if (state == BluetoothConnectionState.disconnected) {
          await databaseRef
              .child("sesiones_pruebas/$sessionId/desconexiones")
              .push()
              .set({
            "timestamp": DateTime.now().toUtc().toIso8601String(),
            "tipo": "ble",
            "evento": "desconexion",
          });
        } else if (state == BluetoothConnectionState.connected) {
          await databaseRef
              .child("sesiones_pruebas/$sessionId/desconexiones")
              .push()
              .set({
            "timestamp": DateTime.now().toUtc().toIso8601String(),
            "tipo": "ble",
            "evento": "reconexion",
          });
          await startListeningToData();
        }
      });

      try {
        await startListeningToData();
      } catch (e) {
        debugPrint("Error en startListeningToData: $e");
        _resetMeasurementState();
        return;
      }

      setState(() {
        isMeasuring = true;
      });
    } catch (e) {
      debugPrint("Error: $e");
      _resetMeasurementState();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al iniciar medición: $e')),
      );
    }
  }

  void _startRssiTimer() {
    if (rssiTimer == null || !rssiTimer!.isActive) {
      rssiTimer = Timer.periodic(Duration(seconds: 1), (_) async {
        try {
          final currentRssi = await device.readRssi();
          debugPrint("RSSI leído: $currentRssi dBm");

          if (mounted) {
            setState(() {
              rssiDisplay = currentRssi;
            });
          }
        } catch (e) {
          debugPrint("Error leyendo RSSI periódico: $e");
        }
      });
    }
  }

  void _resetMeasurementState() {
    if (mounted) {
      setState(() {
        rssiDisplay = 0;
        isMeasuring = false;
      });
    }

    rssiTimer?.cancel();
    rssiTimer = null;
  }

  Future<void> startListeningToData() async {
    if (ppgCharacteristic == null) return;

    await ppgCharacteristic!.setNotifyValue(true);
    dataSubscription?.cancel();

    List<int> incomingBuffer = [];

    dataSubscription = ppgCharacteristic!.value.listen((dataChunk) async {
      final deviceName = device.name;
      incomingBuffer.addAll(dataChunk);

      while (incomingBuffer.length >= 241) {
        final fullBlock = incomingBuffer.sublist(0, 241);
        incomingBuffer = incomingBuffer.sublist(241);

        try {
          final byteData = ByteData.sublistView(Uint8List.fromList(fullBlock));
          final timestampBlock = byteData.getUint32(3, Endian.little);
          final battery = byteData.getUint8(1);
          final memory = byteData.getUint8(2);
          final groupId = byteData.getUint8(0);

          List<Map<String, dynamic>> paquetesGrupo = [];

          for (int i = 0; i < 18; i++) {
            final offset = 7 + (i * 13);
            final seq = byteData.getUint8(offset);

            if (lastPacketIdFromWearable >= 0 &&
                seq < lastPacketIdFromWearable) {
              packetCycleCount += 1;
            }
            lastPacketIdFromWearable = seq;
            final realPacketIdWearable = seq + (packetCycleCount * 256);

            final timestamp = byteData.getUint32(offset + 1, Endian.little);
            final red = byteData.getUint32(offset + 5, Endian.little);
            final ir = byteData.getUint32(offset + 9, Endian.little);
            final checksum = byteData.getUint8(offset + 12);

            final timestampApp = DateTime.now().millisecondsSinceEpoch;
            final timestampFirebaseRx = DateTime.now().millisecondsSinceEpoch;

            packetID++;

            final paquete = {
              "session_id": sessionId,
              "device_id": device.name,
              "packet_id_app": packetID,
              "packet_id_wearable": realPacketIdWearable,
              "timestamp_app": timestampApp,
              "timestamp_wearable": timestamp,
              "timestamp_firebase_rx": timestampFirebaseRx,
              "ir": ir,
              "red": red,
              "battery": battery,
              "memory": memory,
              "group_id": groupId,
              "rssi": rssiDisplay,
              "separation_distance": separationDistance,
            };

            sessionData.add(
              "$packetID,$timestampApp,$realPacketIdWearable,$timestamp,$ir,$red,$rssiDisplay",
            );

            paquetesGrupo.add(paquete);
          }

          // Enviar cada paquete del grupo a Firebase
          for (var paquete in paquetesGrupo) {
            if (hasInternet) {
              try {
                await databaseRef
                    .child(
                  "sesiones_pruebas/$sessionId/paquetes/${paquete['packet_id_app']}",
                )
                    .set(paquete);
              } catch (e) {
                paquetesPendientes.add(paquete);
              }
            } else {
              paquetesPendientes.add(paquete);
            }
          }

          // Actualizar UI
          setState(() {
            batteryLevelDisplay = battery;
            memoryUsageDisplay = memory;
          });
        } catch (e) {
          debugPrint("Error procesando bloque BLE: $e");
        }
      }
    });
  }

  Future<void> stopMeasurement() async {
    if (!isMeasuring) return;

    final confirmar = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('¿Deseas guardar en BASE DE DATOS?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sí'),
          ),
        ],
      ),
    );

    if (confirmar == null) return;

    rssiTimer?.cancel();
    rssiTimer = null;

    try {
      await dataSubscription?.cancel();
      await connectionSubscription?.cancel();
      await connectivitySubscription?.cancel();

      if (ppgCharacteristic != null) {
        await ppgCharacteristic!.setNotifyValue(false);
      }

      if (confirmar) {
        await databaseRef.child("sesion_activa").set(null);
        await databaseRef.child("dispositivo_activo").set(null);

        await saveSegundoPlano(
          context: context,
          tarea: saveMeasurement,
          mensajeCarga: 'Guardando sesión en archivo...',
          mensajeExito: 'Archivo guardado exitosamente',
          mensajeError: 'Error al guardar archivo',
        );

        await saveSegundoPlano(
          context: context,
          tarea: saveSesionBackend,
          mensajeCarga: 'Enviando sesión al backend...',
          mensajeExito: 'Sesión enviada al backend',
          mensajeError: 'Error al enviar al backend',
        );
      } else {
        await databaseRef.child("sesion_activa").set(null);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sesión descartada')),
        );
      }

      setState(() {
        isMeasuring = false;
        sessionData.clear();
        packetID = 0;
        sessionId = "";
        rssiDisplay = 0;
        batteryLevelDisplay = 0;
        memoryUsageDisplay = 0;
      });

    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al detener medición: $e')),
      );
    }
  }

  Future<void> saveSegundoPlano({
    required BuildContext context,
    required Future<void> Function() tarea,
    required String mensajeCarga,
    required String mensajeExito,
    required String mensajeError,
  }) async {
    final scaffold = ScaffoldMessenger.of(context);

    final snackCarga = SnackBar(
      duration: const Duration(days: 1),
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(mensajeCarga)),
        ],
      ),
    );
    scaffold.showSnackBar(snackCarga);

    try {
      await tarea();

      scaffold.clearSnackBars();
      await Future.delayed(const Duration(milliseconds: 300));

      scaffold.showSnackBar(SnackBar(content: Text(mensajeExito)));
    } catch (e) {
      scaffold.clearSnackBars();
      await Future.delayed(const Duration(milliseconds: 300));

      scaffold.showSnackBar(SnackBar(content: Text('$mensajeError: $e')));
    }
  }

  Future<void> saveMeasurement() async {
    final state = GlobalState();
    final String sessionId = 'session_2';
    try {
      final String content = sessionData.isEmpty ? 'vacio' : sessionData.join('\n');
      final Uint8List bytes = Uint8List.fromList(utf8.encode(content));

      final res = await FileSaver.instance.saveFile(
        name: sessionId,
        bytes: bytes,
        ext: 'txt',
        mimeType: MimeType.text,
      );
      print('El resultado es: $res \n');

    } catch (e) {
      throw Exception('Fallo al guardar archivo: $e');
    }
  }

  Future<void> saveSesionBackend() async {
    final state = GlobalState();
    final String? token = state.authToken;
    final String? sesionId = 'session_2';
    final int? usuarioId = state.usuarioId;
    final int? dispositivoId = state.dispositivoId;

    if (token == null || sesionId == null || usuarioId == null || dispositivoId == null) {
      throw Exception('Faltan datos para notificar la sesión');
    }

    final payload = {
      'sesion_nombre': sesionId,
      'usuario_id': usuarioId,
      'dispositivo_id': dispositivoId,
    };

    print('El payload es: $payload \n');

    //final url = Uri.parse('https://wearable-system-deploy.onrender.com/api/guardar_sesion_firebase/');
    final url = Uri.parse('http://192.168.100.11:8000/api/guardar_sesion_firebase/');

    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };

    final response = await http.post(
      url,
      headers: headers,
      body: jsonEncode(payload),
    );

    print('Respuesta del backend: ${response.statusCode} - ${response.body}');

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorText = response.body;
      throw Exception('Error en backend: ${response.statusCode} - $errorText');
    }

    print("Sesión notificada correctamente al backend.");
    await databaseRef.child("sesiones_pruebas").child(sesionId).remove();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (bool didPop) {
        if (didPop) return;

        if (isMeasuring) {
          showDialog(
            context: context,
            barrierDismissible: false,
            builder:
                (context) => AlertDialog(
              title: const Text('Sesión activa'),
              content: const Text('¿Desea salir de la sesión de medición?'),
              actions: [
                TextButton(
                  onPressed:
                      () =>
                      Navigator.of(context).pop(), // Cierra el diálogo
                  child: const Text('Cancelar'),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    stopMeasurement();
                    Navigator.of(context).pop();
                  },
                  child: const Text('Salir'),
                ),
              ],
            ),
          );
        } else {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Control de Captura')),
        body: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ElevatedButton(
                    onPressed: isMeasuring ? null : startMeasurement,
                    style: ElevatedButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: const EdgeInsets.all(24),
                      backgroundColor: Colors.green,
                    ),
                    child: const Icon(Icons.play_arrow, size: 36),
                  ),
                  const SizedBox(width: 50),
                  ElevatedButton(
                    onPressed: isMeasuring ? stopMeasurement : null,
                    style: ElevatedButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: const EdgeInsets.all(24),
                      backgroundColor: Colors.red,
                    ),
                    child: const Icon(Icons.stop, size: 36),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                'Estado de captura: ${isMeasuring ? "Midiendo" : "Detenido"}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Column(
                    children: [
                      const Icon(
                        Icons.battery_full,
                        color: Colors.green,
                        size: 32,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '$batteryLevelDisplay%',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      const Icon(Icons.memory, color: Colors.black, size: 32),
                      const SizedBox(height: 3),
                      Text(
                        '$memoryUsageDisplay/256 Kb',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      const Icon(
                        Icons.bluetooth_audio_sharp,
                        color: Colors.blue,
                        size: 32,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '$rssiDisplay dBm',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                children: const [
                  Text(
                    "Paquetes recibidos",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.builder(
                  itemCount: sessionData.length,
                  itemBuilder:
                      (context, index) => Text(
                    sessionData[index],
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
