import 'dart:async';

/// Controla disparos frequentes (digitação no editor e busca) com suporte
/// a execução imediata via [flush] ao sair da tela ou pausar o app.
class Debouncer {
  Debouncer({required this.delay});

  final Duration delay;
  Timer? _timer;
  FutureOr<void> Function()? _pendingAction;

  bool get hasPending => _pendingAction != null;

  void run(FutureOr<void> Function() action) {
    _pendingAction = action;
    _timer?.cancel();
    _timer = Timer(delay, () {
      final callback = _pendingAction;
      _pendingAction = null;
      _timer = null;
      callback?.call();
    });
  }

  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final callback = _pendingAction;
    _pendingAction = null;
    if (callback != null) {
      await callback();
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _pendingAction = null;
  }
}
