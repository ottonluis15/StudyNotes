/// Gera chaves ordenáveis lexicograficamente (Fractional Indexing) para ordenar
/// matérias e blocos sem precisar reescrever todas as linhas ao reordenar.
abstract final class FractionalIndex {
  static const String _alphabet =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  static const int _base = 62;
  static const String initial = 'V';

  /// Retorna uma chave estritamente entre [before] e [after].
  static String between(String? before, String? after) {
    if (before == null && after == null) return initial;
    if (before == null) return _before(after!);
    if (after == null) return _after(before);

    assert(before.compareTo(after) < 0, 'before deve ser menor que after');

    final maxLen = before.length > after.length ? before.length : after.length;
    final buffer = StringBuffer();

    for (var i = 0; i <= maxLen; i++) {
      final a = i < before.length ? _alphabet.indexOf(before[i]) : 0;
      final b = i < after.length ? _alphabet.indexOf(after[i]) : _base;

      if (a == b) {
        buffer.write(_alphabet[a]);
        continue;
      }

      if (b - a > 1) {
        final mid = (a + b) ~/ 2;
        buffer.write(_alphabet[mid]);
        return buffer.toString();
      }

      // Sem espaço no dígito atual: mantém o dígito de `before` e avança
      // para gerar um sufixo intermediário no próximo nível de precisão.
      buffer.write(_alphabet[a]);
      final nextA = (i + 1) < before.length
          ? _alphabet.indexOf(before[i + 1])
          : 0;
      final mid = (nextA + _base) ~/ 2;
      if (mid > nextA && mid < _base) {
        buffer.write(_alphabet[mid]);
        return buffer.toString();
      }
    }

    buffer.write(_alphabet[_base ~/ 2]);
    return buffer.toString();
  }

  /// Gera [count] chaves espaçadas sequencialmente a partir do início.
  static List<String> generateSequence(int count) {
    final result = <String>[];
    String? prev;
    for (var i = 0; i < count; i++) {
      final next = between(prev, null);
      result.add(next);
      prev = next;
    }
    return result;
  }

  static String _after(String key) {
    for (var i = key.length - 1; i >= 0; i--) {
      final idx = _alphabet.indexOf(key[i]);
      if (idx < _base - 1) {
        return key.substring(0, i) + _alphabet[idx + 1];
      }
    }
    return '${key}V';
  }

  static String _before(String key) {
    for (var i = key.length - 1; i >= 0; i--) {
      final idx = _alphabet.indexOf(key[i]);
      if (idx > 0) {
        final prefix = key.substring(0, i);
        if (idx == 1) {
          return '$prefix${_alphabet[0]}V';
        }
        return prefix + _alphabet[idx - 1];
      }
    }
    return '0V';
  }
}
