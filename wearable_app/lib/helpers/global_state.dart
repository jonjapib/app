class GlobalState {
  static final GlobalState _instance = GlobalState._internal();
  factory GlobalState() => _instance;
  GlobalState._internal();

  int? usuarioId;
  String? authToken;
  String? sesionId;
  int? dispositivoId;
  String? deviceName;
  bool? sessionActive;
}
