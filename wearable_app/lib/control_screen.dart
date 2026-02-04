import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:wearable_app/helpers/global_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum EstadoMedicion {
  desconectado,
  conectadoDetenido,
  conectadoMidiendo,
  reconectando,
}

enum SyncStatus { none, syncing, success, error }

enum SyncType { backup, sesiones, paquetesPendientes }

class SyncUIState {
  final SyncStatus status;
  final SyncType type;
  final String message;
  SyncUIState({
    required this.status,
    required this.type,
    required this.message,
  });
}

class ControlScreen extends StatefulWidget {
  final BluetoothDevice device;
  const ControlScreen({super.key, required this.device});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  late BluetoothDevice device;
  final DatabaseReference databaseRef = FirebaseDatabase.instance.ref();
  static const MethodChannel _blePlatform = MethodChannel('ble_cache_channel');

  //Timers para trabajar en segundo plano
  int sessionFileIndex = 0;
  int sessionFileIndexOff = 0;
  int lastSavedIndex = 0;
  int lastSavedIndexOff = 0;
  Timer? saveTimer;

  int batteryLevelDisplay = 0;
  int memoryUsageDisplay = 0;

  //LATENCIAS
  int? tStartApp;
  int? tReceiveFirstPacket;
  int? tSendNotify;
  int? tReceiveFirstChunk;

  //DatosPendientesDeEnvio
  bool yaEjecutadoInicial = false;
  bool _enviandoPendientes = false;
  int batchSize = 10;

  //Rssi
  int rssiDisplay = 0;
  Timer? rssiTimer;
  bool rssiRunning = false;

  //ReconectionBluettoh
  String connectionStatus = "Conectado";
  Timer? reconnectionTimer;
  bool shouldReconnect = true;
  bool reconnectionActive = false;
  bool isDialogShowing = false;
  late void Function(void Function()) setStateDialogCallback;

  //Meausrement
  bool isMeasuring = false;
  bool isStartInitially = false;
  bool hasConnectedInitially = false;
  Timer? conteoTimer;

  //Session
  EstadoMedicion estadoActual = EstadoMedicion.conectadoDetenido;
  BluetoothConnectionState? connectionStateActual;
  int sessionCount = 0;
  bool sessionActive = false;
  late String sessionId;

  //BloquesDatos Time Real
  int packetID = 0;
  int lastPacketIdFromWearable = -1;
  int packetCycleCount = 0;
  int groupIdSecuencial = 0;
  int lastGroupId = -1;
  List<String> sessionData = [];
  List<Map<String, dynamic>> paquetesPendientes = [];
  double separationDistance = 0.0;
  bool hasInternet = true;

  //BloquesDatos BLE Offline
  int packetID_Off = 0;
  int lastPacketIdFromWearableOff = -1;
  int packetCycleCountOff = 0;
  int groupIdSecuencialOff = 0;
  int lastGroupIdOff = -1;
  List<String> sessionDataOff_BLE = [];
  bool isReceivingBackupData = false;
  String backupMessage = '';
  List<Map<String, dynamic>> paquetesPendientesOff = [];
  bool mostrandoBarraBackup = false;

  //firebase
  Timer? _inactivityTimerBackup;
  Timer? _endOfBackupTimer;

  String get measurementStatus {
    if (connectionStateActual == BluetoothConnectionState.disconnected) {
      return "Desconectado";
    } else if (connectionStateActual == BluetoothConnectionState.connected &&
        !isMeasuring) {
      return "Conectado - detenido";
    } else if (connectionStateActual == BluetoothConnectionState.connected &&
        isMeasuring) {
      return "Conectado - midiendo";
    } else {
      return "Estado desconocido";
    }
  }

  //bluetooh
  StreamSubscription? dataSubscription;
  StreamSubscription? backupDataSubscription;

  StreamSubscription<BluetoothConnectionState>? connectionSubscription;
  StreamSubscription<ConnectivityResult>? connectivitySubscription;
  StreamSubscription<ConnectivityResult>? internetSubscription;

  late BluetoothCharacteristic ppgCharacteristic;
  late BluetoothCharacteristic backupCharacteristic;

  final String ppgServiceUuid = "12345678-1234-5678-1234-56789abcdef0";
  final String ppgCharUuid = "abcdef12-3456-7890-1234-56789abcdef1";
  final String backupCharUuid = "abcdef12-3456-7890-1234-56789abcdef2";

  //Esta es para probar nrF
  //final String ppgServiceUuid = "12345678-1234-5678-1234-56789abcdef0";
  //final String ppgCharUuid = "6aa5000a-6352-4d57-a7b4-003a416fbb0b";
  //final String backupCharUuid = "6aa50009-6352-4d57-a7b4-003a416fbb0b";

  @override
  void initState() {
    super.initState();
    device = widget.device;
    obtenerCrearDispositivo();
    _verificarConexionInicial();
    _inicializarListenerDeConexion();
    _escucharEstadoBluetooth();

    FlutterBluePlus.adapterState.listen((state) {
      if (state == BluetoothAdapterState.off) {
        _verificarYEncenderBluetooth(); // sin await
      }
    });

    //sincronizarPendientesAlInicio();
    _inicializarListenerInternet();
  }

  @override
  void dispose() {
    rssiTimer?.cancel();
    reconnectionTimer?.cancel();
    shouldReconnect = false;
    reconnectionActive = false;
    dataSubscription?.cancel();
    backupDataSubscription?.cancel();
    connectionSubscription?.cancel();
    connectivitySubscription?.cancel();
    internetSubscription?.cancel();
    _inactivityTimerBackup?.cancel();
    _endOfBackupTimer?.cancel();
    conteoTimer?.cancel();
    conteoTimer = null;
    GlobalState().deviceName = '';
    super.dispose();
  }

  SyncUIState syncUIState = SyncUIState(
    status: SyncStatus.none,
    type: SyncType.backup,
    message: '',
  );

  void mostrarSync(SyncType type, String msg) {
    setState(() {
      syncUIState = SyncUIState(
        status: SyncStatus.syncing,
        type: type,
        message: msg,
      );
    });
  }

  void syncExito(String msg) {
    setState(() {
      syncUIState = SyncUIState(
        status: SyncStatus.success,
        type: syncUIState.type,
        message: msg,
      );
    });
    Future.delayed(Duration(seconds: 2), () {
      setState(() {
        syncUIState = SyncUIState(
          status: SyncStatus.none,
          type: syncUIState.type,
          message: '',
        );
      });
    });
  }

  void syncError(String msg) {
    setState(() {
      syncUIState = SyncUIState(
        status: SyncStatus.error,
        type: syncUIState.type,
        message: msg,
      );
    });
    Future.delayed(Duration(seconds: 3), () {
      setState(() {
        syncUIState = SyncUIState(
          status: SyncStatus.none,
          type: syncUIState.type,
          message: '',
        );
      });
    });
  }

  void _inicializarListenerInternet() {
    internetSubscription = Connectivity().onConnectivityChanged.listen((
        result,
        ) {
      bool internetDisponible = result != ConnectivityResult.none;

      if (!internetDisponible) {
        setState(() {
          syncUIState = SyncUIState(
            status: SyncStatus.error,
            type: SyncType.sesiones,
            message: 'No hay internet. Por favor, conéctese',
          );
          hasInternet = false;
        });
      } else {
        setState(() {
          syncUIState = SyncUIState(
            status: SyncStatus.success,
            type: SyncType.sesiones,
            message: 'Conectado de nuevo',
          );
          hasInternet = true;
        });

        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) {
            setState(() {
              syncUIState = SyncUIState(
                status: SyncStatus.none,
                type: syncUIState.type,
                message: '',
              );
            });
          }
        });
      }
    });
  }

  Future<void> _sincronizarPendientesCompleto() async {
    if (_enviandoPendientes) return;
    _enviandoPendientes = true;

    try {
      await enviarTodasSesionesPendientes();
    } finally {
      _enviandoPendientes = false;
    }
  }

  Future<void> _sincronizarPendientesCompleto2() async {
    if (_enviandoPendientes) return;
    _enviandoPendientes = true;

    try {
      await enviarTodasSesionesPendientes();

      if (sessionActive) {
        if (paquetesPendientes.isNotEmpty || paquetesPendientesOff.isNotEmpty) {
          bool exito = await enviarPaquetesPendientes();
          if (exito) {
            paquetesPendientes.clear();
            paquetesPendientesOff.clear();
          } else {
            debugPrint(
              "No se enviaron todos los paquetes pendientes correctamente",
            );
            // No limpiar para reintento futuro
          }
        }
      }
    } finally {
      _enviandoPendientes = false;
    }
  }

  Future<void> sincronizarPendientesAlInicio() async {
    bool internetReal = await tieneInternetReal();
    if (internetReal) {
      print("Al iniciar app: sincronizando sesiones pendientes guardadas...");
      await enviarTodasSesionesPendientes();
    }
  }

  void _resetEndOfBackupTimer() {
    _endOfBackupTimer?.cancel();
    _endOfBackupTimer = Timer(const Duration(seconds: 3), () {
      _endBackupSuccess();
    });
  }

  void _endBackupError() {
    if (!mounted) return;
    setState(() {
      isReceivingBackupData = false;
      mostrandoBarraBackup = false;
    });
    syncError("Error al sincronizar datos del Wearable");
  }

  void _resetInactivityTimerBackup() {
    _inactivityTimerBackup?.cancel();
    _inactivityTimerBackup = Timer(Duration(seconds: 5), () {
      print(
        "Backup: no se reciben datos desde hace 5 segundos, ocultando mensaje...",
      );
      _endBackupSuccess(); // O función para ocultar el texto de sincronización
    });
  }

  Future<void> enviarPaquetesPendientesApp() async {
    if (!hasInternet) return;

    print("Enviando paquetes pendientes APP...");

    List<Map<String, dynamic>> enviados = [];

    if (paquetesPendientes.isNotEmpty) {
      for (var paquete in paquetesPendientes) {
        if (paquete['session_id'] == null || paquete['packet_id_app'] == null) {
          print('[APP] Paquete inválido, se omite.');
          continue;
        }
        try {
          await databaseRef
              .child(
            "sesiones_pruebas/${paquete['session_id']}/paquetesOffline/${paquete['packet_id_app']}",
          )
              .set(paquete);
          enviados.add(paquete);
        } catch (e) {
          print(
            '[APP] Error enviando paquete con ID ${paquete['packet_id_app']}: $e',
          );
        }
      }

      paquetesPendientes.removeWhere((p) => enviados.contains(p));
      print("Se enviaron los paquetes pendientes de APP (${enviados.length})");
    }
  }

  Future<void> enviarPaquetesPendientesBackup() async {
    if (!hasInternet) return;

    print("Enviando paquetes pendientes BLE...");

    List<Map<String, dynamic>> enviadosOff = [];

    if (paquetesPendientesOff.isNotEmpty) {
      for (var paquete in paquetesPendientesOff) {
        if (paquete['session_id'] == null || paquete['packet_id_app'] == null) {
          print('[BLE] Paquete inválido, se omite.');
          continue;
        }
        try {
          await databaseRef
              .child(
            "sesiones_pruebas/${paquete['session_id']}/paquetesOffline_BLE/${paquete['packet_id_app']}",
          )
              .set(paquete);
          enviadosOff.add(paquete);
        } catch (e) {
          print(
            '[BLE] Error enviando paquete con ID ${paquete['packet_id_app']}: $e',
          );
        }
      }

      paquetesPendientesOff.removeWhere((p) => enviadosOff.contains(p));
      print(
        "Se enviaron los paquetes pendientes de BLE (${enviadosOff.length})",
      );
    }
  }

  Future<void> connectAndSetMtu(BluetoothDevice device) async {
    await device.connect(license: License.free);
    final mtuSize = await device.requestMtu(247);
    print("MTU negociado: $mtuSize");
  }

  Future<void> limpiarCacheGatt(String deviceId) async {
    print("El device id MAC es: $deviceId");
    try {
      final result = await _blePlatform.invokeMethod('refreshDeviceCache', {
        'deviceId': deviceId,
      });
      print("Cache BLE limpiada: $result");
    } catch (e) {
      print("Error limpiando cache GATT: $e");
    }
  }

  void _escucharEstadoBluetooth() {
    FlutterBluePlus.adapterState.listen((state) async {
      if (state == BluetoothAdapterState.off) {
        debugPrint('Bluetooth del teléfono APAGADO');
        await _verificarYEncenderBluetooth();
      }
    });
  }

  Future<bool> tieneInternetReal() async {
    try {
      final result = await InternetAddress.lookup('google.com');
      return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  void _inicializarListenerDeConexion() {
    connectionSubscription = widget.device.connectionState.listen((
        state,
        ) async {
      debugPrint("Estado de conexión BLE: $state");

      setState(() {
        connectionStateActual = state;
      });

      if (state == BluetoothConnectionState.disconnected) {
        debugPrint('Wearable desconectado');
        cambiarEstado(EstadoMedicion.desconectado);

        BluetoothAdapterState adapterState =
        await FlutterBluePlus.adapterState.first;
        if (adapterState == BluetoothAdapterState.off) {
          await _verificarYEncenderBluetooth();
          return;
        }

        if (!isDialogShowing) _mostrarDialogoReconectando();

        if (!reconnectionActive) {
          shouldReconnect = true;
          startReconnectionLoop();
        }
      } else if (state == BluetoothConnectionState.connected) {
        if (isDialogShowing) {
          Navigator.of(context, rootNavigator: true).pop();
        }
        cambiarEstado(EstadoMedicion.conectadoDetenido);
      }
    });
  }

  Future<void> _verificarConexionInicial() async {
    final state = await widget.device.connectionState.first;
    debugPrint("Estado inicial de conexión: $state");

    if (state == BluetoothConnectionState.connected) {
      debugPrint("Conexión inicial BLE ya estaba establecida");
      cambiarEstado(
        isMeasuring
            ? EstadoMedicion.conectadoMidiendo
            : EstadoMedicion.conectadoDetenido,
      );
    } else {
      cambiarEstado(EstadoMedicion.desconectado);
    }
  }

  void _mostrarDialogoReconectando() {
    if (!mounted || isDialogShowing) return;

    isDialogShowing = true;
    cambiarEstado(EstadoMedicion.reconectando);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => AlertDialog(
        title: const Text("Reconectando"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text(
              "1-Activa el Bluetooth en ambos dispositivos.\n2-Asegúrate de que estén cerca físicamente.",
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _finalizarReconexion();
            },
            child: const Text("FINALIZAR"),
          ),
        ],
      ),
    ).then((_) => isDialogShowing = false);
  }

  Future<void> startReconnectionLoop() async {
    if (reconnectionActive) return;

    reconnectionActive = true;
    shouldReconnect = true;
    cambiarEstado(EstadoMedicion.reconectando);
    _mostrarDialogoReconectando();

    reconnectionTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!shouldReconnect) {
        reconnectionTimer?.cancel();
        reconnectionActive = false;
        return;
      }

      try {
        debugPrint("Intentando reconectar al dispositivo...");

        // Cancelar suscripciones previas
        dataSubscription?.cancel();
        backupDataSubscription?.cancel();

        // Desconectar antes de reconectar
        await widget.device.disconnect();

        // Intentar conectar
        await widget.device.connect(timeout: const Duration(seconds: 5),license: License.free);
        debugPrint("Reconexión exitosa");

        // Cerrar diálogo si estaba abierto
        if (isDialogShowing) {
          Navigator.of(context, rootNavigator: true).pop();
          isDialogShowing = false;
        }

        reconnectionTimer?.cancel();
        reconnectionActive = false;

        // Resubscribe si estaba midiendo
        if (isMeasuring) {
          cambiarEstado(EstadoMedicion.conectadoMidiendo);
          await connectAndSubscribe();
          await _listenToCharacteristic(ppgCharacteristic, isBackup: false);
          await _listenToCharacteristic(backupCharacteristic, isBackup: true);
          _restartRssiTimer();
        } else {
          cambiarEstado(EstadoMedicion.conectadoDetenido);
        }

        shouldReconnect = false;
      } catch (e) {
        debugPrint("Error al reconectar: $e");
      }
    });
  }

  void _finalizarReconexion() {
    shouldReconnect = false;
    reconnectionTimer?.cancel();
    reconnectionActive = false;

    _resetMeasurementState();

    if (isDialogShowing) {
      try {
        Navigator.of(context, rootNavigator: true).pop();
        isDialogShowing = false;
      } catch (_) {}
    }
  }



  Future<void> _verificarYEncenderBluetooth() async {
    final adapterState = await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      if (!isDialogShowing) {
        await showDialog(
          // recomiendo await para que espere a cerrar el diálogo
          context: context,
          builder:
              (_) => AlertDialog(
            title: Text("Bluetooth apagado"),
            content: Text("Por favor, activa el Bluetooth..."),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text("OK"),
              ),
            ],
          ),
        );
        return; // <-- aquí indico que la función terminó
      }
    }
  }

  void obtenerCrearDispositivo() async {
    final token = GlobalState().authToken ?? '';
    final deviceName = widget.device.name;
    final state = GlobalState();

    // Obtener IP guardada
    final prefs = await SharedPreferences.getInstance();
    final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';

    try {
      final url = Uri.parse(
        'http://$serverIp:8000/api/dispositivos/?nombre=$deviceName',
         // http://localhost:8000
        //https://wearable-system-orv7.onrender.com
        //'http://192.168.100.11:8000/api/dispositivos/?nombre=$deviceName',
      );

      final headers = {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };
      final resp = await http.get(url, headers: headers);

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is List && data.isNotEmpty) {
          state.dispositivoId = data[0]['id'];
          print(
            'Dispositivo existente: $deviceName con ID: ${state.dispositivoId}',
          );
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
    // Obtener IP guardada
    final prefs = await SharedPreferences.getInstance();
    final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';
    final url = Uri.parse(
      'http://$serverIp:8000/api/dispositivos/',
      //'http://192.168.100.11:8000/api/dispositivos/',
      //https://wearable-system-deploy2.onrender.com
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
      throw Exception('Error creando dispositivo: ${response.statusCode}');
    }
  }

  Future<void> startMeasurement() async {
    String wearableName = widget.device.name;
    if (isMeasuring) return;

    separationDistance = 0.0;
    packetID = 0;
    packetID_Off = 0;

    print("Se está trabajando con el dispositivo MAC: ${device.id.str}");
    await limpiarCacheGatt(device.id.str);
    //await device.requestMtu(247);

    try {
      await connectAndSubscribe();

      _initializeSession();

      await databaseRef.child("sesion_activa").set(sessionId);
      await databaseRef
          .child("dispositivo_activo")
          .set(widget.device.name);

      conteoTimer = Timer.periodic(Duration(seconds: 2), (timer) async {
        if (!isMeasuring) {
          timer.cancel();
          return;
        }
        // No necesitas un try-catch aquí.
        // Firebase gestiona la falta de Internet de forma nativa.
        if(hasInternet){
          await databaseRef.child("conteos_sesion/$sessionId").set({
            "packetID": packetID,
            "packetID_Off": packetID_Off,
            "dispositivo_id": wearableName,
            "timestamp": DateTime.now().toIso8601String(),
          });
        }
        print("El dispositivo $widget.device.name se esta contando");
        print("Conteo actualizado: $packetID (On), $packetID_Off (Off)");
      });

      _startRssiTimer();

      final connectionState = await widget.device.connectionState.first;
      if (connectionState == BluetoothConnectionState.connected &&
          !hasConnectedInitially) {
        hasConnectedInitially = true;
        debugPrint("Conexión inicial establecida");
      }

      sessionActive = true;
      cambiarEstado(EstadoMedicion.conectadoDetenido);

      await _listenToCharacteristic(ppgCharacteristic, isBackup: false);
      await _listenToCharacteristic(backupCharacteristic, isBackup: true);

      startAutoSave(sessionId);

      setState(() {
        isMeasuring = true;
      });
    } catch (e) {
      debugPrint("Error al iniciar medición: $e");
      _resetMeasurementState();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al iniciar medición: $e')));
    }
  }

  void startAutoSave(String sessionId) {
    saveTimer = Timer.periodic(const Duration(minutes: 15), (_) async {
      if (lastSavedIndex < sessionData.length) {
        final newPackets = sessionData.sublist(lastSavedIndex);

        final fileName = '${sessionFileIndex}_sesion_$sessionId';
        await saveDataToFile(fileName, newPackets);

        sessionData.removeRange(0, lastSavedIndex + newPackets.length);

        lastSavedIndex = 0;
        sessionFileIndex++;
      }

      // ---------- sessionDataOff_BLE ----------
      if (lastSavedIndexOff < sessionDataOff_BLE.length) {
        final newPacketsOff = sessionDataOff_BLE.sublist(lastSavedIndexOff);

        final fileNameOff = '${sessionFileIndexOff}_BLEoff_$sessionId';
        await saveDataToFile(fileNameOff, newPacketsOff);

        sessionDataOff_BLE.removeRange(
          0,
          lastSavedIndexOff + newPacketsOff.length,
        );
        lastSavedIndexOff = 0;
        sessionFileIndexOff++;
      }
    });
  }

  Future<void> saveDataToFile(
      String fileName,
      List<String> packets, {
        BuildContext? context,
      }) async {
    try {
      final content = packets.isEmpty ? 'vacio' : packets.join('\n');
      //final bytes = Uint8List.fromList(utf8.encode(content));
      final Uint8List bytes = Uint8List.fromList(utf8.encode(content));

      await FileSaver.instance.saveFile(
        name: fileName,
        bytes: bytes,
        ext: 'txt',
        mimeType: MimeType.text,
      );

      print('Archivo $fileName guardado con éxito');

      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Archivo $fileName guardado con éxito')),
        );
      }
    } catch (e) {
      debugPrint('Error al guardar archivo $fileName: $e');
      throw Exception('Error al guardar archivo $fileName: $e');
    }
  }

  void _initializeSession() {
    sessionCount++;
    lastPacketIdFromWearable = -1;
    packetCycleCount = 0;
    packetID = 0;

    sessionId =
    "session_${DateTime.now().millisecondsSinceEpoch}_$sessionCount";
    GlobalState().sesionId = sessionId;

    sessionData
      ..clear()
      ..add("SesionMedicion $sessionCount")
      ..add(
        "groupId,groupIdSec,packetID_app,timestamp_app,PacketIdWearable,realIDWearable,timestamp_wearable,ir,red,timetamp_group",
      );
  }

  Future<void> _listenToCharacteristic(
      BluetoothCharacteristic? characteristic, {
        required bool isBackup,
      }) async {
    if (characteristic == null) return;

    await characteristic!.setNotifyValue(true);

    List<int> buffer = <int>[];
    final subscription = characteristic!.value.listen((chunk) async {
      buffer.addAll(chunk);

      if (isBackup) {
        _onBackupDataReceived(); // Aquí muestras texto y manejas timer fin backup
      }

      while (buffer.length >= 241) {
        final block = buffer.sublist(0, 241);
        buffer.removeRange(0, 241);
        await _processBleBlock(block, isBackup: isBackup);
      }
    });

    if (isBackup) {
      backupDataSubscription?.cancel();
      backupDataSubscription = subscription;
    } else {
      dataSubscription?.cancel();
      dataSubscription = subscription;
    }
  }

  Future<void> _processBleBlock(
      List<int> block, {
        required bool isBackup,
      }) async {
    try {
      final byteData = ByteData.sublistView(Uint8List.fromList(block));

      final groupId = byteData.getUint8(0);
      final battery = byteData.getUint8(1);
      final memory = byteData.getUint8(2);
      final timestampBlock = byteData.getUint32(3, Endian.little);

      if (isBackup) {
        if (lastGroupIdOff >= 0 && groupId < lastGroupIdOff) groupIdSecuencialOff++;
        lastGroupIdOff = groupId;
      } else {
        if (lastGroupId >= 0 && groupId < lastGroupId) groupIdSecuencial++;
        lastGroupId = groupId;
      }

      final groupIdAbs =
          groupId + ((isBackup ? groupIdSecuencialOff : groupIdSecuencial) * 256);

      final paquetesGrupo = <Map<String, dynamic>>[];
      final timestampAppSend = DateTime.now().millisecondsSinceEpoch;

      for (int i = 0; i < 18; i++) {
        final offset = 7 + (i * 13);
        final seq = byteData.getUint8(offset);

        if (isBackup) {
          if (lastPacketIdFromWearableOff >= 0 && seq < lastPacketIdFromWearableOff) {
            packetCycleCountOff++;
          }
          lastPacketIdFromWearableOff = seq;
        } else {
          if (lastPacketIdFromWearable >= 0 && seq < lastPacketIdFromWearable) {
            packetCycleCount++;
          }
          lastPacketIdFromWearable = seq;
        }

        final realPacketIdWearable =
            seq + ((isBackup ? packetCycleCountOff : packetCycleCount) * 256);
        final timestamp = byteData.getUint32(offset + 1, Endian.little);
        final red = byteData.getUint32(offset + 5, Endian.little);
        final ir = byteData.getUint32(offset + 9, Endian.little);
        final timestampApp = DateTime.now().millisecondsSinceEpoch;

        if (isBackup) {
          packetID_Off++;
        } else {
          packetID++;
        }

        final paquete = {
          "session_id": sessionId,
          "device_id": widget.device.name,
          "packet_id_app": isBackup ? packetID_Off : packetID,
          "packet_id_wearable": realPacketIdWearable,
          "id_real_wearable": seq,
          "timestamp_app": timestampApp,
          "timestamp_app_send": timestampAppSend,
          "timestamp_wearable": timestamp,
          "ir": ir,
          "red": red,
          "battery": battery,
          "memory": memory,
          "timestamp_group": timestampBlock,
          "group_id": groupIdAbs,
          "group_id_real": groupId,
          "rssi": rssiDisplay,
          "separation_distance": separationDistance,
        };

        if (isBackup) {
          sessionDataOff_BLE.add(
            "$groupId,$groupIdAbs,${packetID_Off},$timestampApp,$realPacketIdWearable,$seq,$timestamp,$ir,$red,$timestampBlock",
          );
        } else {
          sessionData.add(
            "$groupId,$groupIdAbs,${packetID},$timestampApp,$realPacketIdWearable,$seq,$timestamp,$ir,$red,$timestampBlock",
          );
        }

        paquetesGrupo.add(paquete);
      }

      final cola = isBackup ? paquetesPendientesOff : paquetesPendientes;
      cola.addAll(paquetesGrupo);

      _intentarSubirPendientes(isBackup);

      if (!isBackup) {
        setState(() {
          batteryLevelDisplay = battery;
          memoryUsageDisplay = memory;
        });
      }
    } catch (e) {
      debugPrint("Error procesando bloque BLE ${isBackup ? 'offline Pendiente' : ''}: $e");
    }
  }

  Future<void> _intentarSubirPendientes(bool isBackup) async {
    bool internetOk = await tieneInternetReal();
    if (!internetOk) return;

    final cola = isBackup ? paquetesPendientesOff : paquetesPendientes;

    final paquetesAEnviar = List<Map<String, dynamic>>.from(cola);
    cola.clear();

    for (var paquete in paquetesAEnviar) {
      try {
        await databaseRef
            .child(
          isBackup
              ? "sesiones_pruebas/${paquete['session_id']}/paquetesOffline_BLE/${paquete['packet_id_app']}"
              : "sesiones_pruebas/${paquete['session_id']}/paquetes/${paquete['packet_id_app']}",
        )
            .set({
          ...paquete,
          "timestamp_firebase_rx": {".sv": "timestamp"},
        });
      } catch (e) {
        cola.add(paquete);
      }
    }
  }

  void _onBackupDataReceived() {
    if (!isReceivingBackupData) {
      if (!mounted) return;
      mostrarSync(
        SyncType.backup,
        "Sincronizando datos pendientes del Wearable...",
      );
      setState(() {
        isReceivingBackupData = true;
      });
    }
    _resetEndOfBackupTimer();
    _resetInactivityTimerBackup();
  }

  void _endBackupSuccess() {
    if (!mounted) return;
    setState(() {
      isReceivingBackupData = false;
      mostrandoBarraBackup = false;
    });
    syncExito("Datos del Wearable sincronizados");
  }

  Future<void> connectAndSubscribe() async {
    const String ppgServiceUuid = "12345678-1234-5678-1234-56789abcdef0";
    const String ppgCharUuid = "abcdef12-3456-7890-1234-56789abcdef1";
    const String backupCharUuid = "abcdef12-3456-7890-1234-56789abcdef2";

    print("🔍 Descubriendo servicios...");
    List<BluetoothService> services = await device.discoverServices();

    BluetoothService? ppgService = services.firstWhere(
          (service) =>
      service.uuid.toString().toLowerCase() == ppgServiceUuid.toLowerCase(),
      orElse: () => throw Exception("Servicio PPG no encontrado."),
    );

    ppgCharacteristic = ppgService.characteristics.firstWhere(
          (c) => c.uuid.toString().toLowerCase() == ppgCharUuid.toLowerCase(),
      orElse:
          () => throw Exception("Característica de tiempo real no encontrada."),
    );

    backupCharacteristic = ppgService.characteristics.firstWhere(
          (c) => c.uuid.toString().toLowerCase() == backupCharUuid.toLowerCase(),
      orElse:
          () => throw Exception("Característica de respaldo no encontrada."),
    );

    print("✅ Características encontradas.");

    cambiarEstado(EstadoMedicion.conectadoMidiendo);
  }

  Future<bool> enviarLotePaquetesPendientes(
      List<Map<String, dynamic>> paquetes,
      String subRuta,
      ) async {
    try {
      for (var paquete in paquetes) {
        await databaseRef
            .child(
          "sesiones_pruebas/${paquete['session_id']}/$subRuta/${paquete['packet_id_app']}",
        )
            .set(paquete);
      }
      return true;
    } catch (e) {
      debugPrint('Error enviando lote de paquetes a $subRuta: $e');
      return false;
    }
  }

  Future<bool> enviarPaquetesPendientesPorLotes(
      List<Map<String, dynamic>> paquetesPendientes,
      String subRuta,
      ) async {
    const int batchSize = 10;
    bool todoEnviado = true;

    while (paquetesPendientes.isNotEmpty) {
      final lote = paquetesPendientes.take(batchSize).toList();

      mostrarSync(
        SyncType.paquetesPendientes,
        "Enviando paquetes pendientes... ${paquetesPendientes.length} restantes",
      );

      bool exito = await enviarLotePaquetesPendientes(lote, subRuta);

      if (!exito) {
        todoEnviado = false;
        // Salir para reintentar más tarde
        break;
      } else {
        paquetesPendientes.removeRange(0, lote.length);
      }

      await Future.delayed(const Duration(milliseconds: 500));
    }

    if (paquetesPendientes.isEmpty) {
      syncExito("Todos los paquetes pendientes fueron sincronizados");
    } else {
      syncError("Error enviando paquetes pendientes, reintentando luego");
    }

    return todoEnviado;
  }

  Future<void> stopMeasurement() async {
    if (!isMeasuring) return;

    final confirmar = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder:
          (context) => AlertDialog(
        title: const Text('¿Deseas detener la medición?'),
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

    if (confirmar != true) {
      return;
    }

    try {
      // 1. Detener escuchas a características BLE
      await dataSubscription?.cancel();
      await backupDataSubscription?.cancel();
      dataSubscription = null;
      backupDataSubscription = null;

      // 2. Detener timers y reconexión
      rssiTimer?.cancel();
      rssiTimer = null;
      conteoTimer?.cancel();
      conteoTimer = null;
      reconnectionTimer?.cancel();
      reconnectionTimer = null;
      saveTimer?.cancel();
      saveTimer = null;
      shouldReconnect = false;
      reconnectionActive = false;

      // Guardar paquetes pendientes de sessionData
      if (lastSavedIndex < sessionData.length) {
        final newPackets = sessionData.sublist(lastSavedIndex);
        final fileName = '${sessionFileIndex}_sesion_$sessionId';
        try {
          await saveDataToFile(fileName, newPackets, context: context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Archivo $fileName guardado con éxito')),
          );
          sessionFileIndex++;
          lastSavedIndex = sessionData.length;
        } catch (e) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error al guardar $fileName: $e')),
          );
        }
      }

      // Guardar paquetes pendientes de sessionDataOff_BLE
      if (lastSavedIndexOff < sessionDataOff_BLE.length) {
        final newPacketsOff = sessionDataOff_BLE.sublist(lastSavedIndexOff);
        final fileNameOff = '${sessionFileIndexOff}_BLEoff_$sessionId';
        try {
          await saveDataToFile(fileNameOff, newPacketsOff, context: context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Archivo $fileNameOff guardado con éxito')),
          );
          sessionFileIndexOff++;
          lastSavedIndexOff = sessionDataOff_BLE.length;
        } catch (e) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error al guardar $fileNameOff: $e')),
          );
        }
      }

      cambiarEstado(EstadoMedicion.conectadoDetenido);

      final tieneInternet = await tieneInternetReal();

      if (tieneInternet) {
        await databaseRef.child("sesion_activa").set(null);
        await databaseRef.child("dispositivo_activo").set(null);
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al detener medición: $e')));
    } finally {
      _resetMeasurementState();
      sessionActive = false;
      setState(() {
        isMeasuring = false;
      });
    }
  }

  // Función para limpiar variables y listas al detener
  void _limpiarEstadoMedicion() {
    setState(() {
      isMeasuring = false;
      packetID = 0;
      packetID_Off = 0;
      sessionId = "";
      rssiDisplay = 0;
      batteryLevelDisplay = 0;
      memoryUsageDisplay = 0;

      lastPacketIdFromWearable = -1;
      packetCycleCount = 0;
      groupIdSecuencial = 0;
      lastGroupId = -1;

      lastPacketIdFromWearableOff = -1;
      packetCycleCountOff = 0;
      groupIdSecuencialOff = 0;
      lastGroupIdOff = -1;

      separationDistance = 0.0;
      paquetesPendientes.clear();
      paquetesPendientesOff.clear();

      tStartApp = null;
      tReceiveFirstPacket = null;
    });
  }

  Future<void> borrarConteoSesion(String sessionId) async {
    try {
      await databaseRef.child("conteos_sesion/$sessionId").remove();
      print("Rama conteos_sesion/$sessionId borrada correctamente.");
    } catch (e) {
      debugPrint("Error borrando rama conteos_sesion/$sessionId: $e");
    }
  }

  // Función para guardar sesión y listas en archivos txt
  Future<void> _guardarSesionYArchivos(BuildContext context) async {
    await saveMeasurement(context);
    await saveMeasurementOff(context);
  }

  Future<void> guardarListaEnArchivoTexto(
      String nombreArchivo,
      List<String> lista,
      ) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/$nombreArchivo.txt';
      final file = File(path);
      final contenido = lista.join('\n');
      await file.writeAsString(contenido);
      print('Archivo $nombreArchivo.txt guardado en $path');
    } catch (e) {
      debugPrint('Error guardando archivo $nombreArchivo.txt: $e');
    }
  }

  // Funciones placeholder para guardar pendientes localmente (JSON es recomendable)
  Future<void> guardarPaquetesPendientesLocalmente(
      String sessionId,
      List<Map<String, dynamic>> paquetes,
      ) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/paquetesPendientes_$sessionId.json';
      final file = File(path);
      await file.writeAsString(jsonEncode(paquetes));
      print('Paquetes pendientes guardados localmente en $path');
    } catch (e) {
      debugPrint('Error guardando paquetes pendientes localmente: $e');
    }
  }

  // Funciones placeholder para guardar pendientes localmente (JSON es recomendable)
  Future<void> guardarPaquetesPendientesLocalmenteOff(
      String sessionId,
      List<Map<String, dynamic>> paquetes,
      ) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/paquetesPendientesOff_$sessionId.json';
      final file = File(path);
      await file.writeAsString(jsonEncode(paquetes));
      print('Paquetes pendientes Off guardados localmente en $path');
    } catch (e) {
      debugPrint('Error guardando paquetes pendientes Off localmente: $e');
    }
  }

  Future<void> enviarNotificacionGuardadoSesion(String sessionId) async {
    await databaseRef.child("notificaciones_guardado/$sessionId").set({
      "timestamp": DateTime.now().toIso8601String(),
      "sessionId": sessionId,
      "estado": "guardado",
    });
    print("Notificación de guardado enviada para sesión $sessionId");
  }

  Future<void> guardarNotificacionPendienteLocal(String sessionId) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/notificacionPendiente_$sessionId.json';
      final file = File(path);
      final notificacion = {
        "timestamp": DateTime.now().toIso8601String(),
        "sessionId": sessionId,
        "estado": "guardado_pendiente",
      };
      await file.writeAsString(jsonEncode(notificacion));
      print(
        "Notificación pendiente guardada localmente para sesión $sessionId",
      );
    } catch (e) {
      debugPrint("Error guardando notificación pendiente localmente: $e");
    }
  }

  Future<List<Map<String, dynamic>>> _leerPaquetesPendientesLocalmente(
      String sessionId,
      ) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/paquetesPendientes_$sessionId.json';
      final file = File(path);
      if (!await file.exists()) return [];
      final contenido = await file.readAsString();
      final List<dynamic> jsonList = jsonDecode(contenido);
      return List<Map<String, dynamic>>.from(jsonList);
    } catch (e) {
      debugPrint('Error leyendo paquetes pendientes localmente: $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> _leerPaquetesPendientesOffLocalmente(
      String sessionId,
      ) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/paquetesPendientesOff_$sessionId.json';
      final file = File(path);
      if (!await file.exists()) return [];
      final contenido = await file.readAsString();
      final List<dynamic> jsonList = jsonDecode(contenido);
      return List<Map<String, dynamic>>.from(jsonList);
    } catch (e) {
      debugPrint('Error leyendo paquetes pendientes Off localmente: $e');
      return [];
    }
  }

  Future<Map<String, dynamic>?> _leerNotificacionPendienteLocalmente(
      String sessionId,
      ) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/notificacionPendiente_$sessionId.json';
      final file = File(path);
      if (!await file.exists()) return null;
      final contenido = await file.readAsString();
      return jsonDecode(contenido) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('Error leyendo notificación pendiente localmente: $e');
      return null;
    }
  }

  Future<void> _eliminarArchivo(String fileName) async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final path = '${directory.path}/$fileName';
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
        debugPrint('Archivo $fileName eliminado.');
      }
    } catch (e) {
      debugPrint('Error eliminando archivo $fileName: $e');
    }
  }

  Future<bool> sincronizarPaquetesPendientesSiHayInternet(
      String sessionId,
      ) async {
    final connected = await Connectivity().checkConnectivity();
    if (connected == ConnectivityResult.none) return false;

    List<Map<String, dynamic>> pendientesMain =
    await _leerPaquetesPendientesLocalmente(sessionId);
    List<Map<String, dynamic>> pendientesOff =
    await _leerPaquetesPendientesOffLocalmente(sessionId);
    Map<String, dynamic>? notificacionPendiente =
    await _leerNotificacionPendienteLocalmente(sessionId);

    bool mainEnviado = pendientesMain.isEmpty;
    bool offEnviado = pendientesOff.isEmpty;

    try {
      if (pendientesMain.isNotEmpty) {
        // Aquí capturamos el resultado del envío por lotes
        mainEnviado = await enviarPaquetesPendientesPorLotes(
          pendientesMain,
          "paquetes",
        );
        if (mainEnviado) {
          await _eliminarArchivo('paquetesPendientes_$sessionId.json');
        }
      }
    } catch (e) {
      debugPrint('Error enviando paquetes pendientes MAIN: $e');
    }

    try {
      if (pendientesOff.isNotEmpty) {
        offEnviado = await enviarPaquetesPendientesPorLotes(
          pendientesOff,
          "paquetesOffline_BLE",
        );
        if (offEnviado) {
          await _eliminarArchivo('paquetesPendientesOff_$sessionId.json');
        }
      }
    } catch (e) {
      debugPrint('Error enviando paquetes pendientes OFF: $e');
    }

    if (notificacionPendiente != null) {
      if (mainEnviado && offEnviado) {
        try {
          //await saveSesionBackend(sessionId);
          await _eliminarArchivo('notificacionPendiente_$sessionId.json');
          return true; // todo ok
        } catch (e) {
          debugPrint('Error notificando backend: $e');
          return false; // fallo notificación
        }
      } else {
        debugPrint(
          'No se notificó backend porque aún hay paquetes pendientes no enviados',
        );
        return false;
      }
    }

    // Si no hay notificación pendiente, consideramos todo sincronizado
    return true;
  }

  //ULTIMATE
  Future<void> enviarPaquetesPendientesDesdeLista(
      List<Map<String, dynamic>> listaPaquetes,
      ) async {
    for (var paquete in listaPaquetes) {
      await databaseRef
          .child(
        "sesiones_pruebas/${paquete['session_id']}/paquetesOffline/${paquete['packet_id_app']}",
      )
          .set(paquete);
    }
  }

  //ULTIMATE
  Future<void> enviarPaquetesPendientesBackupDesdeLista(
      List<Map<String, dynamic>> listaPaquetes,
      ) async {
    for (var paquete in listaPaquetes) {
      await databaseRef
          .child(
        "sesiones_pruebas/${paquete['session_id']}/paquetesOffline_BLE/${paquete['packet_id_app']}",
      )
          .set(paquete);
    }
  }

  Future<List<String>> obtenerSesionesPendientesGuardadas() async {
    final directory = await getApplicationDocumentsDirectory();

    final files = directory.listSync().where(
          (f) => f.path.contains('notificacionPendiente_'),
    );

    List<String> sesiones = [];
    for (final file in files) {
      final nombreArchivo = file.uri.pathSegments.last;
      final sessionId = nombreArchivo
          .replaceAll('notificacionPendiente_', '')
          .replaceAll('.json', '');
      sesiones.add(sessionId);
    }

    return sesiones;
  }

  Future<void> enviarTodasSesionesPendientes() async {
    mostrarSync(SyncType.sesiones, "Enviando sesiones guardadas pendientes!");

    final sesionesPendientes = await obtenerSesionesPendientesGuardadas();

    try {
      for (String sessionId in sesionesPendientes) {
        print("Sincronizando sesión pendiente: $sessionId");
        await sincronizarPaquetesPendientesSiHayInternet(sessionId);
      }
      syncExito("SESIONES GUARDADAS! - Sincronizadas correctamente");
    } catch (e) {
      debugPrint("Error sincronizando sesiones pendientes: $e");
      syncError("Error al enviar sesiones guardadas");
    }
  }

  //FUNCIONES ANTIGUAS
  Future<void> saveMeasurement(BuildContext context) async {
    try {
      final String content =
      sessionData.isEmpty ? 'vacio' : sessionData.join('\n');
      final Uint8List bytes = Uint8List.fromList(utf8.encode(content));

      await FileSaver.instance.saveFile(
        name: sessionId,
        bytes: bytes,
        ext: 'txt',
        mimeType: MimeType.text,
      );

      // Mostrar mensaje éxito
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Archivo sessionData guardado con éxito')),
      );

      print('Archivo $sessionId.txt guardado con éxito');
    } catch (e) {
      debugPrint('Fallo al guardar archivo: $e');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al guardar archivo: $e')));
      throw Exception('Fallo al guardar archivo: $e');
    }
  }

  Future<void> saveMeasurementOff(BuildContext context) async {
    try {
      final String content =
      sessionDataOff_BLE.isEmpty ? 'vacio' : sessionDataOff_BLE.join('\n');
      final Uint8List bytes = Uint8List.fromList(utf8.encode(content));

      await FileSaver.instance.saveFile(
        name: 'BLEoff_$sessionId',
        bytes: bytes,
        ext: 'txt',
        mimeType: MimeType.text,
      );

      // Mostrar mensaje éxito
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Archivo sessionDataOff_BLE guardado con éxito'),
        ),
      );

      print('Archivo BLEoff_$sessionId.txt guardado con éxito');
    } catch (e) {
      debugPrint('Fallo al guardar archivo BLE offline: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al guardar archivo BLE offline: $e')),
      );
      throw Exception('Fallo al guardar archivo BLE offline: $e');
    }
  }

  Future<void> saveSesionBackend(String sessionId) async {
    try {
      final state = GlobalState();
      final String? token = state.authToken;
      final int? usuarioId = state.usuarioId;
      final int? dispositivoId = state.dispositivoId;

      if (token == null ||
          sessionId.isEmpty ||
          usuarioId == null ||
          dispositivoId == null) {
        throw Exception('Faltan datos para notificar la sesión');
      }

      final payload = {
        'sesion_nombre': sessionId,
        'usuario_id': usuarioId,
        'dispositivo_id': dispositivoId,
      };

      print('El payload es: $payload \n');
      // Obtener IP guardada
      final prefs = await SharedPreferences.getInstance();
      final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';

      final url = Uri.parse(
        'http://$serverIp :8000/api/guardar_sesion_firebase/',
      );
      //https://wearable-system-orv7.onrender.com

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

      // Aceptar 200, 201 y 202 como respuestas exitosas
      if (response.statusCode != 200 &&
          response.statusCode != 201 &&
          response.statusCode != 202) {
        final errorText = response.body;
        throw Exception(
          'Error en backend: ${response.statusCode} - $errorText',
        );
      }

      print("Sesión notificada correctamente al backend.");
    } catch (e) {
      debugPrint('Error al guardar sesión en backend: $e');
      rethrow; // Para que el caller pueda capturar el error si lo necesita
    }
  }

  Future<void> guardarSesionPendienteBackend(String sesionId) async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/sesiones_pendientes_backend.json');

    List<String> pendientes = [];
    if (await file.exists()) {
      final content = await file.readAsString();
      pendientes = List<String>.from(jsonDecode(content));
    }

    if (!pendientes.contains(sesionId)) {
      pendientes.add(sesionId);
      await file.writeAsString(jsonEncode(pendientes));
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

  Future<void> enviarSesionesPendientesBackend() async {
    print("Enviar sesionesPendientes Backend");
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/sesiones_pendientes_backend.json');
    print("nombre de archivo de sesiones pendientes: $file");

    if (!await file.exists()) return;

    final content = await file.readAsString();
    List<String> pendientes = List<String>.from(jsonDecode(content));
    print(pendientes);

    List<String> enviadas = [];
    print(enviadas);

    for (var sesionId in pendientes) {
      try {
        final state = GlobalState();
        final String? token = state.authToken;
        final int? usuarioId = state.usuarioId;
        final int? dispositivoId = state.dispositivoId;

        if (token == null || usuarioId == null || dispositivoId == null) {
          throw Exception('Faltan datos para notificar la sesión');
        }

        final payload = {
          'sesion_nombre': sesionId,
          'usuario_id': usuarioId,
          'dispositivo_id': dispositivoId,
        };

        print(payload);
        final prefs = await SharedPreferences.getInstance();
        final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';
        final url = Uri.parse(
          'http://$serverIp:8000/api/guardar_sesion_firebase/',
        );
        //https://wearable-system-orv7.onrender.com/api/guardar_sesion_firebase/
        //final url = Uri.parse('http://192.168.100.11:8000/api/guardar_sesion_firebase/');

        final headers = {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        };

        final response = await http.post(
          url,
          headers: headers,
          body: jsonEncode(payload),
        );

        if (response.statusCode == 200 || response.statusCode == 201) {
          enviadas.add(sesionId);
          print("sesiones pendientes, fueron guardadas!!");
          await databaseRef.child("sesiones_pruebas").child(sesionId).remove();
        } else {
          throw Exception('Error backend: ${response.statusCode}');
        }
      } catch (e) {
        debugPrint('Error enviando sesión $sesionId: $e');
      }
    }

    pendientes.removeWhere((id) => enviadas.contains(id));
    await file.writeAsString(jsonEncode(pendientes));
  }

  //ULTIMATE
  Future<bool> enviarPaquetesPendientes() async {
    if (!hasInternet) return false;

    bool exitoApp = true;
    bool exitoBle = true;

    if (paquetesPendientes.isNotEmpty) {
      exitoApp = await enviarPaquetesPendientesPorLotes(
        paquetesPendientes,
        "paquetes",
      );
    }

    if (paquetesPendientesOff.isNotEmpty) {
      exitoBle = await enviarPaquetesPendientesPorLotes(
        paquetesPendientesOff,
        "paquetesOffline_BLE",
      );
    }

    return exitoApp && exitoBle;
  }

  void _restartRssiTimer() {
    rssiTimer?.cancel();
    rssiTimer = null;
    rssiRunning = false;
    _startRssiTimer();
  }

  void _startRssiTimer() {
    if (rssiRunning) return;

    rssiRunning = true;
    rssiTimer = Timer.periodic(Duration(seconds: 1), (_) async {
      if (!mounted || !widget.device.isConnected) return;

      try {
        final currentRssi = await widget.device.readRssi();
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

  void _resetMeasurementState() {
    if (mounted) {
      setState(() {
        isMeasuring = false;
        cambiarEstado(EstadoMedicion.desconectado);
        sessionData.clear();
        sessionDataOff_BLE.clear();
        paquetesPendientes.clear();
        paquetesPendientesOff.clear();
        sessionFileIndex = 0;
        lastSavedIndex = 0;
        sessionFileIndexOff = 0;
        lastSavedIndexOff = 0;

        packetID = 0;
        packetID_Off = 0;

        sessionId = "";
        rssiDisplay = 0;
        batteryLevelDisplay = 0;
        memoryUsageDisplay = 0;

        lastPacketIdFromWearable = -1;
        packetCycleCount = 0;
        groupIdSecuencial = 0;
        lastGroupId = -1;
        lastPacketIdFromWearableOff = -1;
        packetCycleCountOff = 0;
        groupIdSecuencialOff = 0;
        lastGroupIdOff = -1;

        separationDistance = 0.0;
        paquetesPendientes.clear();
        paquetesPendientesOff.clear();
      });
    }

    rssiRunning = false;
    rssiTimer?.cancel();
    rssiTimer = null;

    reconnectionTimer?.cancel();
    reconnectionTimer = null;

    shouldReconnect = false;

    dataSubscription?.cancel();
    dataSubscription = null;
    backupDataSubscription?.cancel();
    backupDataSubscription = null;

    connectivitySubscription?.cancel();
    connectivitySubscription = null;
    connectionSubscription?.cancel();
    connectionSubscription = null;
  }

  void cambiarEstado(EstadoMedicion nuevoEstado) {
    if (mounted) {
      setState(() {
        estadoActual = nuevoEstado;
      });
    }
  }

  Color get statusColor {
    switch (measurementStatus) {
      case "Desconectado":
        return Colors.red;
      case "Conectado - detenido":
        return Colors.orange;
      case "Conectado - midiendo":
        return Colors.green;
      default:
        return Colors.grey;
    }
  }

  Color _colorPorEstado(SyncStatus status) {
    switch (status) {
      case SyncStatus.syncing:
        return Colors.black87;
      case SyncStatus.success:
        return Colors.green;
      case SyncStatus.error:
        return Colors.red;
      default:
        return Colors.transparent;
    }
  }

  IconData _iconPorEstado(SyncStatus status) {
    switch (status) {
      case SyncStatus.success:
        return Icons.check_circle;
      case SyncStatus.error:
        return Icons.error;
      default:
        return Icons.sync;
    }
  }

  @override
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
              title: const Text('Medición en curso'),
              content: const Text(
                'Debe detener la sesión de medición antes de salir.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Aceptar'),
                ),
              ],
            ),
          );
        } else {
          _resetMeasurementState();
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Control de Captura')),
        body: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(18.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Botones de inicio/parada con tamaños dinámicos
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Botón Play
                      Container(
                        //duration: const Duration(milliseconds: 300),
                        //curve: Curves.easeInOut,
                        padding: EdgeInsets.all(isMeasuring ? 14 : 24),
                        decoration: BoxDecoration(
                          color:
                          isMeasuring
                              ? Colors
                              .grey
                              .shade400 // Inactivo (gris)
                              : Colors.green, // Activo
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          iconSize: 30,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                            maxWidth: 48,
                            maxHeight: 48,
                          ),
                          icon: const Icon(Icons.play_arrow),
                          color: Colors.white,
                          onPressed:
                          isMeasuring
                              ? null
                              : () async => await startMeasurement(),
                        ),
                      ),
                      const SizedBox(width: 40),

                      // Botón Stop
                      Container(
                        //duration: const Duration(milliseconds: 300),
                        //curve: Curves.easeInOut,
                        padding: EdgeInsets.all(isMeasuring ? 24 : 14),
                        decoration: BoxDecoration(
                          color:
                          isMeasuring
                              ? Colors
                              .red // Activo
                              : Colors.grey.shade400, // Inactivo (gris)
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          iconSize: 30,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                            maxWidth: 48,
                            maxHeight: 48,
                          ),
                          icon: const Icon(Icons.stop),
                          color: Colors.white,
                          onPressed: isMeasuring ? stopMeasurement : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Estado
                  Text(
                    'Estado de captura: $measurementStatus',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Indicadores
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
                          const Icon(
                            Icons.memory,
                            color: Colors.black,
                            size: 32,
                          ),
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
                          if (isMeasuring)
                            Text(
                              '$rssiDisplay dBm',
                              style: const TextStyle(fontSize: 12),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Lista de paquetes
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

            if (syncUIState.status != SyncStatus.none)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  color: _colorPorEstado(syncUIState.status),
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 20,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (syncUIState.status == SyncStatus.syncing)
                        const SizedBox(
                          height: 16,
                          width: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Colors.white,
                            ),
                          ),
                        )
                      else
                        Icon(
                          _iconPorEstado(syncUIState.status),
                          color: Colors.white,
                          size: 18,
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          syncUIState.message,
                          style: const TextStyle(color: Colors.white),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
