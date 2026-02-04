import 'package:flutter/material.dart';
import 'package:wearable_app/widgets/custom_header.dart';
import 'simple_ip_dialog.dart';



class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) {
    // Obtengo ancho, alto y orientación
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final orientation = MediaQuery.of(context).orientation;

    final horizontalPadding = screenWidth * 0.06;
    final bool isPortrait = orientation == Orientation.portrait;

    final buttonHeight = isPortrait ? screenHeight * 0.07 : screenHeight * 0.12;
    final spacingLarge = isPortrait ? screenHeight * 0.05 : screenHeight * 0.1;
    final spacingMedium = isPortrait ? screenHeight * 0.025 : screenHeight * 0.05;

    final subtitleFontSize = 16.0;
    final buttonFontSize = screenWidth * 0.045;

    return Scaffold(
      body: Column(
        children: [
          // 🔹 Header con botón de configuración
          CustomHeader(
            title: 'Menú principal',
            action: IconButton(
              icon: const Icon(Icons.settings, color: Colors.white),
              onPressed: () async {
                final ip = await showDialog<String>(
                  context: context,
                  builder: (context) => SimpleIpDialog(),
                );

                if (ip != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('IP actualizada')),
                  );
                }
              },
            ),
          ),

          // Contenido
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Selecciona una opción para continuar',
                    style: TextStyle(
                      fontSize: subtitleFontSize,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),

                  SizedBox(height: spacingLarge),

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
                      icon: const Icon(Icons.monitor_heart, size: 28),
                      label: Text(
                        'Iniciar nueva medición',
                        style: TextStyle(fontSize: buttonFontSize),
                      ),
                      onPressed: () {
                        Navigator.pushReplacementNamed(context, '/home');
                      },
                    ),
                  ),

                  SizedBox(height: spacingMedium),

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
                      icon: const Icon(Icons.history, size: 28),
                      label: Text(
                        'Ver sesiones guardadas',
                        style: TextStyle(fontSize: buttonFontSize),
                      ),
                      onPressed: () {
                        Navigator.pushNamed(context, '/sessions');
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
