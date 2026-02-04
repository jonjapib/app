import 'package:flutter/material.dart';


class CustomHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onBack;
  final Widget? action;

  const CustomHeader({
    Key? key,
    required this.title,
    this.onBack,
    this.action,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.only(
        top: screenHeight * 0.03,
        bottom: screenHeight * 0.04,
        left: 8,
        right: 8,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF00334c),
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(30),
          bottomRight: Radius.circular(30),
        ),
      ),
      child: SafeArea(
        child: Row(
          children: [
            // ⬅️ Botón atrás
            if (onBack != null)
              IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: onBack,
              )
            else
              const SizedBox(width: 48),

            // 🏷️ Título
            Expanded(
              child: Center(
                child: Text(
                  title,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: screenWidth * 0.06,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),

            // ⚙️ Acción derecha
            if (action != null)
              action!
            else
              const SizedBox(width: 48),
          ],
        ),
      ),
    );
  }
}
