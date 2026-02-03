import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:location/location.dart' as loc;
import 'package:wearable_app/helpers/global_state.dart';
import 'package:wearable_app/widgets/custom_header.dart';
import 'dart:async'; // ⚠️ Importa esta librería para usar StreamSubscription
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'control_screen.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // 1. Variable para manejar la suscripción al stream de escaneo
  StreamSubscription<List<ScanResult>>? _scanSubscription;

  List<ScanResult> dispositivos = [];

  Future<void> escanearDispositivos() async {
    // ⚠️ Importante: Detén el escaneo anterior y cancela la suscripción
    // antes de comenzar uno nuevo.
    await FlutterBluePlus.stopScan();
    await _scanSubscription?.cancel();

    await [
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location
    ].request();

    if (!(await FlutterBluePlus.isOn)) {
      await showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Bluetooth desactivado'),
          content: const Text('Por favor activa el Bluetooth para continuar.'),
          actions: [
            TextButton(
              child: const Text('OK'),
              onPressed: () async {
                await FlutterBluePlus.turnOn();
                Navigator.of(context).pop();
              },
            ),
          ],
        ),
      );
      return;
    }

    if (!await verificarUbicacion()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Ubicación desactivada. No se puede escanear.")),
      );
      return;
    }

    setState(() => dispositivos = []);

    // 2. Asigna la suscripción a la variable
    _scanSubscription = FlutterBluePlus.scanResults.listen((results) {
      // ⚠️ Comprueba si el widget está montado antes de llamar a setState()
      if (mounted) {
        setState(() {
          dispositivos = results.where((r) => r.device.name.isNotEmpty).toList();
        });
      }
    });

    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 5));

    await agregarDispositivosConectados();

    setState(() {});

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Escaneo completado')),
    );
  }

  // 3. Método para limpiar los recursos al salir de la pantalla
  @override
  void dispose() {
    // Cancela la suscripción al stream
    _scanSubscription?.cancel();
    // Detén el escaneo de Bluetooth
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  Future<bool> verificarUbicacion() async {
    loc.Location location = loc.Location();

    bool serviceEnabled = await location.serviceEnabled();
    if (!serviceEnabled) {
      serviceEnabled = await location.requestService();
      if (!serviceEnabled) return false;
    }

    loc.PermissionStatus permissionGranted = await location.hasPermission();
    if (permissionGranted == loc.PermissionStatus.denied) {
      permissionGranted = await location.requestPermission();
      if (permissionGranted != loc.PermissionStatus.granted) return false;
    }

    return true;
  }

  Future<void> agregarDispositivosConectados() async {
    List<BluetoothDevice> conectados = await FlutterBluePlus.connectedDevices;

    for (BluetoothDevice d in conectados) {
      if (d.name.isNotEmpty && !dispositivos.any((r) => r.device.id == d.id)) {
        dispositivos.add(
          ScanResult(
            device: d,
            rssi: -50,
            advertisementData: AdvertisementData(
              advName: d.name,
              appearance: 0,
              connectable: true,
              manufacturerData: const {},
              serviceData: const {},
              serviceUuids: const [],
              txPowerLevel: null,
            ),
            timeStamp: DateTime.now(),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Detectar orientación y tamaño pantalla
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final orientation = MediaQuery.of(context).orientation;
    final bool isPortrait = orientation == Orientation.portrait;

    // Padding horizontal y vertical adaptativo
    final horizontalPadding = screenWidth * 0.06;
    final verticalPadding = screenHeight * (isPortrait ? 0.02 : 0.015);

    // Tamaños de fuente adaptados
    final titleFontSize = isPortrait ? screenWidth * 0.06 : screenWidth * 0.05;
    final subtitleFontSize = isPortrait ? 14.0 : screenWidth * 0.03;
    final buttonFontSize = isPortrait ? screenWidth * 0.045 : screenWidth * 0.04;

    // Altura botón adaptable
    final buttonHeight = isPortrait ? screenHeight * 0.07 : screenHeight * 0.12;

    // Espacios verticales adaptativos
    final verticalSpacingLarge = isPortrait ? screenHeight * 0.025 : screenHeight * 0.03;
    final verticalSpacingMedium = isPortrait ? screenHeight * 0.015 : screenHeight * 0.02;

    return WillPopScope(
      onWillPop: () async {
        Navigator.pushReplacementNamed(context, '/welcome');
        return false;
      },
      child: Scaffold(
        body: Column(
          children: [
            // Header azul con bordes redondeados abajo
            CustomHeader(
              title: 'Escanear dispositivos',
              onBack: () {
                Navigator.pushReplacementNamed(context, '/welcome');
              },
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: verticalPadding),
                child: Column(
                  children: [
                    Text(
                      'Busca y conecta tu dispositivo wearable',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: subtitleFontSize,
                        fontWeight: FontWeight.w500,
                      ),
                    ),

                    SizedBox(height: verticalSpacingLarge),

                    SizedBox(
                      width: double.infinity,
                      height: buttonHeight,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00334c),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(Icons.bluetooth_searching, size: 28),
                        label: Text(
                          'Iniciar escaneo',
                          style: TextStyle(fontSize: buttonFontSize),
                        ),
                        onPressed: escanearDispositivos,
                      ),
                    ),

                    SizedBox(height: verticalSpacingLarge),

                    Expanded(
                      child: dispositivos.isEmpty
                          ? Center(
                        child: Text(
                          'No se encontraron dispositivos',
                          style: TextStyle(
                            fontSize: subtitleFontSize,
                            color: Colors.grey,
                          ),
                        ),
                      )
                          : ListView.builder(
                        itemCount: dispositivos.length,
                        itemBuilder: (context, index) {
                          final device = dispositivos[index].device;
                          final rssi = dispositivos[index].rssi;
                          return ListTile(
                            title: Text(
                              device.name,
                              style: TextStyle(fontSize: buttonFontSize, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              "MAC: ${device.id} - RSSI: $rssi",
                              style: TextStyle(fontSize: subtitleFontSize),
                            ),
                            trailing: const Icon(Icons.bluetooth, color: Color(0xFF00334c)),
                            onTap: () async {
                              try {
                                await device.connect(license: License.free);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text("Conectando a ${device.name} ...")),
                                );
                                GlobalState().deviceName = device.name;

                                // ⚠️ Antes de navegar, detén el escaneo
                                FlutterBluePlus.stopScan();
                                // Navegamos a ControlScreen
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (_) => ControlScreen(device: device)),
                                );
                              } catch (e) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text("Error al conectar: $e")),
                                );
                              }
                            },

                          );
                        },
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