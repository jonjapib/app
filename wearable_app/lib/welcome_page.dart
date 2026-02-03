import 'package:flutter/material.dart';
import 'package:wearable_app/widgets/custom_header.dart';

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) {
    // Obtengo ancho, alto y orientación
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final orientation = MediaQuery.of(context).orientation;

    // Paddings horizontales fijos
    final horizontalPadding = screenWidth * 0.06;

    // Tamaños dinámicos de botón y espaciado según orientación
    final bool isPortrait = orientation == Orientation.portrait;

    final buttonHeight = isPortrait ? screenHeight * 0.07 : screenHeight * 0.12;
    final spacingLarge = isPortrait ? screenHeight * 0.05 : screenHeight * 0.1;
    final spacingMedium = isPortrait ? screenHeight * 0.025 : screenHeight * 0.05;

    // Tamaño fijo de texto para subtítulo (ni muy pequeño ni muy grande)
    final subtitleFontSize = 16.0;

    // Tamaños de texto para botones (relativos al ancho)
    final buttonFontSize = screenWidth * 0.045;

      return Scaffold(
        body: Column(
          children: [
            // Header azul con bordes redondeados abajo
            const CustomHeader(title: 'Menú principal'),
            // Contenido expandido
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
