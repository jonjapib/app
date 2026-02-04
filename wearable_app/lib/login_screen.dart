import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:wearable_app/helpers/global_state.dart';
import 'package:wearable_app/welcome_page.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

const primaryColor = Color(0xFF00334c);

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    // Obtener IP guardada

    final prefs = await SharedPreferences.getInstance();
    final serverIp = prefs.getString('server_ip') ?? '192.168.100.11';

    final url = Uri.parse(
      'http://$serverIp:8000/api/token/',
        //http://localhost:8000/api/token/'
      //https://wearable-system-orv7.onrender
    );

    try {
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': _usernameController.text.trim(),
          'password': _passwordController.text.trim(),
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final accessToken = data['access'];
        final refreshToken = data['refresh'];
        final userId = data['user_id'];

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('access_token', accessToken);
        await prefs.setString('refresh_token', refreshToken);
        await prefs.setInt('usuario_id', userId);

        GlobalState state = GlobalState();
        state.authToken = accessToken;
        state.usuarioId = userId;

        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const WelcomePage()),
        );
      } else if (response.statusCode == 401) {
        setState(() {
          _errorMessage = 'Usuario o contraseña incorrectos';
        });
      } else {
        setState(() {
          _errorMessage = 'Error inesperado, inténtalo más tarde';
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Error de conexión: $e';
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final orientation = MediaQuery.of(context).orientation;
    final bool isPortrait = orientation == Orientation.portrait;

    // Tamaños manuales para orientación vertical (ajusta a tu gusto)
    const double manualHorizontalPadding = 24.0;
    const double manualVerticalPaddingHeader = 20.0;
    const double manualVerticalPaddingBody = 16.0;
    const double manualLogoSize = 150.0;
    const double manualFontSizeHeader = 24.0;
    const double manualFontSizeTitle = 20.0;
    const double manualFontSizeError = 16.0;
    const double manualFontSizeButton = 16.0;

    // Aplicar tamaños según orientación
    final double horizontalPadding =
        isPortrait ? manualHorizontalPadding : size.width * 0.06;
    final double verticalPaddingHeader =
        isPortrait ? manualVerticalPaddingHeader : size.height * 0.03;
    final double verticalPaddingBody =
        isPortrait ? manualVerticalPaddingBody : size.height * 0.025;
    final double logoSize = isPortrait ? manualLogoSize : size.width * 0.24;
    final double fontSizeHeader =
        isPortrait ? manualFontSizeHeader : size.width * 0.06;
    final double fontSizeTitle =
        isPortrait ? manualFontSizeTitle : size.width * 0.05;
    final double fontSizeError =
        isPortrait ? manualFontSizeError : size.width * 0.04;
    final double fontSizeButton =
        isPortrait ? manualFontSizeButton : size.width * 0.045;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: Column(
            children: [
              // Encabezado azul con bordes redondeados
              Container(
                width: double.infinity,
                padding: EdgeInsets.only(
                  top: verticalPaddingHeader,
                  bottom: verticalPaddingHeader * 0.8,
                ),
                decoration: const BoxDecoration(
                  color: primaryColor,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(30),
                    bottomRight: Radius.circular(30),
                  ),
                ),
                child: Center(
                  child: Text(
                    'Bienvenido',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: fontSizeHeader,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),

              SizedBox(height: verticalPaddingBody),

              Image.asset(
                'assets/logonest.png',
                width: logoSize,
                height: logoSize,
                fit: BoxFit.contain,
              ),

              SizedBox(height: verticalPaddingBody * 0.7),

              Text(
                'Iniciar sesión',
                style: TextStyle(
                  fontSize: fontSizeTitle,
                  fontWeight: FontWeight.w600,
                ),
              ),

              SizedBox(height: verticalPaddingBody),

              Form(
                key: _formKey,
                child: Column(
                  children: [
                    if (_errorMessage != null)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: verticalPaddingBody * 0.8,
                        ),
                        child: Text(
                          _errorMessage!,
                          style: TextStyle(
                            color: Colors.red,
                            fontSize: fontSizeError,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),

                    TextFormField(
                      controller: _usernameController,
                      style: const TextStyle(fontSize: 14), // texto más pequeño
                      decoration: InputDecoration(
                        labelText: 'Usuario',
                        labelStyle: const TextStyle(
                          fontSize: 14,
                        ), // tamaño del label más pequeño
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.person, size: 20),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 12,
                        ), // menos alto
                      ),
                      validator:
                          (value) =>
                              value == null || value.isEmpty
                                  ? 'Ingresa tu usuario'
                                  : null,
                    ),

                    SizedBox(height: verticalPaddingBody * 0.6),

                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      style: const TextStyle(fontSize: 14), // texto más pequeño
                      decoration: InputDecoration(
                        labelText: 'Contraseña',
                        labelStyle: const TextStyle(
                          fontSize: 14,
                        ), // label más pequeño
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(
                          Icons.lock,
                          size: 20,
                        ), // icono más pequeño
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_off
                                : Icons.visibility,
                            color: primaryColor,
                            size: 20, // tamaño ícono más pequeño
                          ),
                          onPressed: () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 12,
                        ), // menos alto
                      ),
                      validator:
                          (value) =>
                              value == null || value.isEmpty
                                  ? 'Ingresa tu contraseña'
                                  : null,
                    ),

                    SizedBox(height: verticalPaddingBody),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child:
                          _isLoading
                              ? const Center(child: CircularProgressIndicator())
                              : ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: primaryColor,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                onPressed: _login,
                                child: Text(
                                  'Ingresar',
                                  style: TextStyle(
                                    fontSize: fontSizeButton,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                    ),

                    SizedBox(height: verticalPaddingBody),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
